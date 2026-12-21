// ============================================================================
// Edge Function: compras-avisos  (C2)
// Alerta de itens PENDENTES NOVOS (ainda não avisados) para o admin do Compras.
//
// Deploy com verify_jwt = FALSE. A autenticação é um SEGREDO COMPARTILHADO no
// header "x-compras-secret", conferido em TEMPO CONSTANTE contra a env
// COMPRAS_AVISOS_SECRET. Sem segredo configurado => recusa tudo (fail-closed).
//
// Faz SÓ duas coisas, nada além:
//   { "action": "listar" }            -> devolve os pendentes novos (SEM R$). NÃO marca.
//   { "action": "ack", "ids":[...] }  -> marca avisado_em=now() nesses ids. Devolve quantos.
//
// O fluxo "marca só depois do e-mail sair" é do Apps Script: ele chama "listar",
// envia o e-mail, e SÓ se enviou chama "ack" com os ids. Se o e-mail falhar,
// não chama "ack" e os itens voltam na próxima hora.
//
// NUNCA retorna valor em R$: o retorno vem do RPC compras_avisos_listar(), que
// só expõe coleção, fornecedor, insumo, cor, qtd, unidade, quem_pediu, data_limite (+id).
// Usa a service_role só no servidor (env); nunca no navegador.
// ============================================================================

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const SECRET = Deno.env.get("COMPRAS_AVISOS_SECRET") ?? "";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ACK_MAX = 500;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// Comparação em tempo constante, sem vazar o tamanho: compara os digests SHA-256.
async function segredoConfere(recebido: string): Promise<boolean> {
  if (!SECRET) return false;
  const enc = new TextEncoder();
  const a = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(recebido)));
  const b = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(SECRET)));
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}

Deno.serve(async (req) => {
  // Só POST. Nada de OPTIONS/GET/etc.
  if (req.method !== "POST") return json({ error: "Método não permitido." }, 405);

  // Fail-closed: sem segredo no servidor, recusa tudo.
  if (!SECRET) return json({ error: "Função não configurada." }, 503);

  // Segredo no header, em tempo constante.
  const recebido = req.headers.get("x-compras-secret") ?? "";
  if (!(await segredoConfere(recebido))) return json({ error: "Não autorizado." }, 401);

  let payload: Record<string, any>;
  try { payload = await req.json(); } catch { return json({ error: "JSON inválido." }, 400); }
  const action = payload?.action;

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    // ---- listar: pendentes novos, SEM marcar, SEM R$ ----
    if (action === "listar") {
      const { data, error } = await admin.rpc("compras_avisos_listar");
      if (error) throw error;
      const itens = data ?? [];
      return json({ total: itens.length, itens });
    }

    // ---- ack: marca avisado_em nos ids informados ----
    if (action === "ack") {
      const ids = Array.isArray(payload.ids) ? payload.ids : null;
      if (!ids || ids.length === 0) return json({ error: "ids ausentes." }, 400);
      if (ids.length > ACK_MAX) return json({ error: "ids demais (máx. 500)." }, 400);
      if (!ids.every((x: unknown) => typeof x === "string" && UUID_RE.test(x))) {
        return json({ error: "ids inválidos (esperado UUID)." }, 400);
      }
      const { data, error } = await admin.rpc("compras_avisos_marcar", { p_ids: ids });
      if (error) throw error;
      return json({ marcados: Number(data ?? 0) });
    }

    return json({ error: "Ação desconhecida." }, 400);
  } catch (e) {
    // Não vaza detalhe ao chamador; detalhe fica no log da função.
    console.error("compras-avisos erro:", (e as Error)?.message ?? e);
    return json({ error: "Erro interno." }, 500);
  }
});
