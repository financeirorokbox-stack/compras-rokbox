// ============================================================================
// Edge Function: compras-usuarios
// Gerencia usuários do sistema de Compras (Rokbox).
//
// Deploy com verify_jwt = TRUE. Além disso, confere a cada chamada se quem chama
// é ADMIN DO COMPRAS — isto é, app_metadata.compras_papel === 'admin' (específico do
// Compras; NÃO o role do Gestão/Painel). A função NUNCA atribui compras_papel='admin'
// (só os 3 papéis compras_*); o admin do Compras só se define por SQL.
// Usa a service_role key só no servidor (variável de ambiente); nunca no navegador.
//
// REGRAS DE OURO:
//  - NUNCA escreve nem altera a chave "role" (é do Gestão e libera o sistema_dados).
//    Só grava/atualiza app_metadata.compras_papel.
//  - compras_papel só aceita: compras_estilista | compras_producao | compras_solicitante.
//  - Usuário que já existe no Auth (ex.: vendas do Gestão) é VINCULADO ao Compras
//    sem trocar senha e sem banir: mantém o acesso de hoje.
//  - Só mexe em auth.users (compras_papel) e na tabela compras_perfis.
//    Nada de sistema_dados, acessos, historico, conferencia, bling-sync.
// ============================================================================

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;

const PAPEIS = ["compras_estilista", "compras_producao", "compras_solicitante"];
const BAN_LONGO = "876600h"; // ~100 anos = bloqueado

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

// É uma conta do Gestão? (tem a chave "role" preenchida)
function temRoleGestao(user: any): boolean {
  const role = user?.app_metadata?.role;
  return typeof role === "string" && role.length > 0;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Método não permitido." }, 405);

  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Sem token." }, 401);

  // 1) Identifica o chamador pelo JWT.
  const asCaller = createClient(SUPABASE_URL, ANON, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user: caller }, error: userErr } = await asCaller.auth.getUser();
  if (userErr || !caller) return json({ error: "Sessão inválida." }, 401);

  // 2) Só admin DO COMPRAS (app_metadata.compras_papel = 'admin'; NÃO o role do Gestão/Painel).
  if (caller.app_metadata?.compras_papel !== "admin") {
    return json({ error: "Acesso restrito ao administrador do Compras." }, 403);
  }

  // 3) Cliente service_role para as operações administrativas.
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let payload: Record<string, any>;
  try { payload = await req.json(); } catch { return json({ error: "JSON inválido." }, 400); }
  const action = payload.action;

  // Helpers que usam o service_role.
  async function acharPorEmail(email: string) {
    const { data, error } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
    if (error) throw error;
    return data.users.find((u) => (u.email ?? "").toLowerCase() === email) ?? null;
  }
  async function acharPorId(id: string) {
    const { data, error } = await admin.auth.admin.getUserById(id);
    if (error) throw error;
    return data.user;
  }
  async function perfilPapel(id: string): Promise<string | null> {
    const { data } = await admin.from("compras_perfis").select("papel").eq("user_id", id).maybeSingle();
    return data?.papel ?? null;
  }

  try {
    // ---------------------------------------------------------------- listar
    if (action === "listar") {
      const { data: perfis, error: pErr } = await admin
        .from("compras_perfis")
        .select("user_id, nome, papel, ativo, criado_em")
        .order("criado_em", { ascending: true });
      if (pErr) throw pErr;

      const { data: lista, error: lErr } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
      if (lErr) throw lErr;
      const porId = new Map(lista.users.map((u) => [u.id, u]));

      const usuarios = (perfis ?? []).map((p) => {
        const u: any = porId.get(p.user_id);
        return {
          user_id: p.user_id,
          nome: p.nome,
          papel: p.papel,
          ativo: p.ativo,
          email: u?.email ?? "(sem e-mail)",
          gestao: temRoleGestao(u),
          senha_provisoria: u?.user_metadata?.senha_provisoria === true,
        };
      });
      return json({ usuarios });
    }

    // ----------------------------------------------------------------- criar
    if (action === "criar") {
      const nome = String(payload.nome ?? "").trim();
      const email = String(payload.email ?? "").trim().toLowerCase();
      const papel = String(payload.papel ?? "");
      const senha = String(payload.senha ?? "");
      if (!nome) return json({ error: "Informe o nome." }, 400);
      if (!email) return json({ error: "Informe o e-mail." }, 400);
      if (!PAPEIS.includes(papel)) return json({ error: "Papel inválido." }, 400);

      const existente = await acharPorEmail(email);

      if (existente) {
        // Já tem login (provavelmente Gestão): VINCULA sem mexer na senha/role.
        // updateUserById faz merge no app_metadata -> preserva "role".
        await admin.auth.admin.updateUserById(existente.id, {
          app_metadata: { compras_papel: papel },
        });
        const { error: upErr } = await admin.from("compras_perfis").upsert({
          user_id: existente.id, nome, papel, ativo: true,
        });
        if (upErr) throw upErr;
        return json({ ok: true, existente: true, user_id: existente.id });
      }

      // Usuário novo: precisa de senha inicial e troca no 1º acesso.
      if (senha.length < 8) return json({ error: "A senha inicial precisa de ao menos 8 caracteres." }, 400);
      const { data: novo, error: cErr } = await admin.auth.admin.createUser({
        email,
        password: senha,
        email_confirm: true,
        app_metadata: { compras_papel: papel }, // nunca grava "role"
        user_metadata: { nome, senha_provisoria: true },
      });
      if (cErr) throw cErr;

      const { error: iErr } = await admin.from("compras_perfis").insert({
        user_id: novo.user.id, nome, papel, ativo: true,
      });
      if (iErr) { await admin.auth.admin.deleteUser(novo.user.id); throw iErr; }
      return json({ ok: true, existente: false, user_id: novo.user.id });
    }

    // ------------------------------------------------------------- atualizar
    if (action === "atualizar") {
      const userId = String(payload.user_id ?? "");
      if (!userId) return json({ error: "user_id ausente." }, 400);
      if (userId === caller.id) return json({ error: "Não é possível alterar a própria conta aqui." }, 400);

      const mudarPapel = payload.papel !== undefined;
      const mudarAtivo = payload.ativo !== undefined;
      if (!mudarPapel && !mudarAtivo) return json({ error: "Nada para atualizar." }, 400);

      const alvo = await acharPorId(userId);
      const ehGestao = temRoleGestao(alvo);
      const perfilUpd: Record<string, unknown> = {};

      // Valor final de app_metadata.compras_papel:
      //   undefined = não mexer | null = remover | string = gravar.
      // Sempre por merge: NUNCA toca na chave "role".
      let novoComprasPapel: string | null | undefined = undefined;

      if (mudarPapel) {
        const papel = String(payload.papel);
        if (!PAPEIS.includes(papel)) return json({ error: "Papel inválido." }, 400);
        perfilUpd.papel = papel;
        novoComprasPapel = papel;
      }

      if (mudarAtivo) {
        const ativo = payload.ativo === true;
        perfilUpd.ativo = ativo;
        if (ativo) {
          // Reativar: regrava compras_papel a partir do papel em compras_perfis.
          const papelEfetivo = mudarPapel ? String(payload.papel) : await perfilPapel(userId);
          novoComprasPapel = papelEfetivo ?? novoComprasPapel;
          if (!ehGestao) await admin.auth.admin.updateUserById(userId, { ban_duration: "none" });
        } else {
          // Desativar (inclusive conta do Gestão): remove compras_papel, sem tocar no role.
          novoComprasPapel = null;
          // Conta só-Compras também é banida; conta do Gestão mantém o acesso de hoje.
          if (!ehGestao) await admin.auth.admin.updateUserById(userId, { ban_duration: BAN_LONGO });
        }
      }

      if (novoComprasPapel !== undefined) {
        // merge: grava/remove só compras_papel; preserva role, provider, providers…
        await admin.auth.admin.updateUserById(userId, { app_metadata: { compras_papel: novoComprasPapel } });
      }

      const { error: uErr } = await admin.from("compras_perfis").update(perfilUpd).eq("user_id", userId);
      if (uErr) throw uErr;
      return json({ ok: true });
    }

    // --------------------------------------------------------- resetar_senha
    if (action === "resetar_senha") {
      const userId = String(payload.user_id ?? "");
      const senha = String(payload.senha ?? "");
      if (!userId) return json({ error: "user_id ausente." }, 400);
      if (senha.length < 8) return json({ error: "A senha precisa de ao menos 8 caracteres." }, 400);

      const alvo = await acharPorId(userId);
      if (temRoleGestao(alvo)) {
        return json({ error: "Esse usuário também usa o Gestão; a senha é gerenciada lá e não pode ser redefinida aqui." }, 400);
      }
      await admin.auth.admin.updateUserById(userId, {
        password: senha,
        user_metadata: { senha_provisoria: true },
      });
      return json({ ok: true });
    }

    return json({ error: "Ação desconhecida." }, 400);
  } catch (e) {
    return json({ error: (e as Error).message ?? "Erro interno." }, 400);
  }
});
