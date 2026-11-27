// ============================================================================
// Edge Function: compras-usuarios
// Gerencia usuários do sistema de Compras (Rokbox).
//
// Deploy com verify_jwt = TRUE. Além disso, esta função confere, a cada chamada,
// se quem chama é ADMIN (app_metadata.papel = 'admin'). Usa a service_role key
// apenas no servidor (variável de ambiente) — nunca vai para o navegador.
//
// Isolamento: só mexe em auth.users e na tabela compras_perfis. Não toca em
// sistema_dados, acessos, historico, conferencia nem bling-sync.
// ============================================================================

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY")!;

const PAPEIS = ["admin", "compras_estilista", "compras_producao", "compras_solicitante"];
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

  // 2) Confere se é admin.
  if ((caller.app_metadata as Record<string, unknown>)?.papel !== "admin") {
    return json({ error: "Acesso restrito ao administrador." }, 403);
  }

  // 3) Cliente com service_role para as operações administrativas.
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  let payload: Record<string, any>;
  try { payload = await req.json(); } catch { return json({ error: "JSON inválido." }, 400); }
  const action = payload.action;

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
        const u = porId.get(p.user_id);
        return {
          user_id: p.user_id,
          nome: p.nome,
          papel: p.papel,
          ativo: p.ativo,
          email: u?.email ?? "(sem e-mail)",
          senha_provisoria: (u?.user_metadata as Record<string, unknown>)?.senha_provisoria === true,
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
      if (senha.length < 8) return json({ error: "A senha inicial precisa de ao menos 8 caracteres." }, 400);

      const { data: novo, error: cErr } = await admin.auth.admin.createUser({
        email,
        password: senha,
        email_confirm: true,
        app_metadata: { papel },
        user_metadata: { nome, senha_provisoria: true },
      });
      if (cErr) throw cErr;

      const { error: iErr } = await admin.from("compras_perfis").insert({
        user_id: novo.user.id, nome, papel, ativo: true,
      });
      if (iErr) {
        // desfaz o usuário se o perfil falhar, para não deixar lixo
        await admin.auth.admin.deleteUser(novo.user.id);
        throw iErr;
      }
      return json({ ok: true, user_id: novo.user.id });
    }

    // ------------------------------------------------------------- atualizar
    if (action === "atualizar") {
      const userId = String(payload.user_id ?? "");
      if (!userId) return json({ error: "user_id ausente." }, 400);

      const mudarPapel = payload.papel !== undefined;
      const mudarAtivo = payload.ativo !== undefined;
      if (!mudarPapel && !mudarAtivo) return json({ error: "Nada para atualizar." }, 400);

      // Protege o próprio admin de se bloquear/rebaixar sem querer.
      if (userId === caller.id && mudarAtivo && payload.ativo === false)
        return json({ error: "Você não pode desativar a si mesmo." }, 400);
      if (userId === caller.id && mudarPapel && payload.papel !== "admin")
        return json({ error: "Você não pode remover seu próprio acesso de admin." }, 400);

      const perfilUpd: Record<string, unknown> = {};

      if (mudarPapel) {
        const papel = String(payload.papel);
        if (!PAPEIS.includes(papel)) return json({ error: "Papel inválido." }, 400);
        perfilUpd.papel = papel;
        await admin.auth.admin.updateUserById(userId, { app_metadata: { papel } });
      }

      if (mudarAtivo) {
        const ativo = payload.ativo === true;
        perfilUpd.ativo = ativo;
        // Desativar = banir o usuário no Auth (bloqueia login). Reativar = tirar o ban.
        await admin.auth.admin.updateUserById(userId, { ban_duration: ativo ? "none" : BAN_LONGO });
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
