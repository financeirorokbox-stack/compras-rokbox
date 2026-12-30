// Núcleo compartilhado do Compras Rokbox.
// Usa o mesmo Supabase do Gestão, mas só lê/grava tabelas com prefixo "compras_".
// NÃO toca em sistema_dados, acessos, historico, conferencia nem bling-sync.
//
// Papéis:
//   - ADMIN do Compras = quem tem app_metadata.role === 'admin' (chave do Gestão).
//     O Compras NUNCA escreve nem altera essa chave "role".
//   - Papel de Compras fica em app_metadata.compras_papel (chave separada),
//     com valores compras_estilista | compras_producao | compras_solicitante.
//   Assim um usuário do Gestão (ex.: vendas) pode ganhar compras_solicitante
//   sem perder o acesso de hoje.

const CFG = window.COMPRAS_CONFIG;

const sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true },
});

// Rótulos para exibição (inclui admin).
const PAPEIS = {
  admin: "Administrador",
  compras_estilista: "Compras — Estilista",
  compras_producao: "Compras — Produção",
  compras_solicitante: "Compras — Solicitante",
};

// Papéis que o Compras pode atribuir (NÃO inclui admin).
const PAPEIS_COMPRAS = {
  compras_solicitante: "Compras — Solicitante",
  compras_producao: "Compras — Produção",
  compras_estilista: "Compras — Estilista",
};

// ---- Sessão / papel ----------------------------------------------------

async function obterSessao() {
  const { data } = await sb.auth.getSession();
  return data.session || null;
}

function ehAdmin(session) {
  // Admin do Compras = app_metadata.compras_papel === 'admin' (específico do Compras;
  // NÃO o 'role' do Gestão/Painel). O +admin do Painel não é admin do Compras.
  return session?.user?.app_metadata?.compras_papel === "admin";
}

function papelCompras(session) {
  return session?.user?.app_metadata?.compras_papel || null;
}

function senhaProvisoria(session) {
  return session?.user?.user_metadata?.senha_provisoria === true;
}

async function obterPerfil(userId) {
  // Lê a linha em compras_perfis via RLS (cada um a sua; admin todas).
  const { data, error } = await sb
    .from("compras_perfis")
    .select("user_id, nome, papel, ativo, criado_em")
    .eq("user_id", userId)
    .maybeSingle();
  if (error) { console.warn("compras_perfis:", error.message); return null; }
  return data;
}

// Protege uma página: exige login, acesso ativo e, se preciso, troca de senha.
// opcoes.exigirAdmin = true bloqueia quem não for admin.
async function protegerPagina(opcoes = {}) {
  const session = await obterSessao();
  if (!session) { location.replace("index.html"); return null; }

  if (senhaProvisoria(session) && !opcoes.permitirSenhaProvisoria) {
    location.replace("trocar-senha.html");
    return null;
  }

  const admin = ehAdmin(session);

  if (admin) {
    // Admin acessa tudo; não depende de linha em compras_perfis.
    const nome = session.user.user_metadata?.nome || session.user.email || "Administrador";
    return { session, admin: true, papel: "admin", perfil: { nome, papel: "admin", ativo: true } };
  }

  // Demais: precisa de linha ativa em compras_perfis.
  const perfil = await obterPerfil(session.user.id);
  if (!perfil || perfil.ativo === false) {
    await sb.auth.signOut();
    location.replace("index.html?inativo=1");
    return null;
  }
  if (opcoes.exigirAdmin) { location.replace("app.html"); return null; }
  return { session, admin: false, papel: perfil.papel, perfil };
}

async function sair() {
  await sb.auth.signOut();
  location.replace("index.html");
}

// ---- Chamada à Edge Function (admin) -----------------------------------

async function chamarUsuariosFn(payload) {
  const { data: { session } } = await sb.auth.getSession();
  if (!session) throw new Error("Sem sessão.");
  const url = `${CFG.SUPABASE_URL}/functions/v1/${CFG.EDGE_FUNCTION_USUARIOS}`;
  const resp = await fetch(url, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${session.access_token}`,
      apikey: CFG.SUPABASE_PUBLISHABLE_KEY,
    },
    body: JSON.stringify(payload),
  });
  const texto = await resp.text();
  let corpo;
  try { corpo = texto ? JSON.parse(texto) : {}; } catch { corpo = { raw: texto }; }
  if (!resp.ok) throw new Error(corpo?.error || `Erro ${resp.status}`);
  return corpo;
}

// ---- UI ----------------------------------------------------------------

function qs(sel) { return document.querySelector(sel); }
function nomePapel(papel) { return PAPEIS[papel] || papel || "—"; }

function montarCabecalho(ctx) {
  const el = qs("#topbar");
  if (!el) return;
  el.innerHTML = `
    <div class="brand">Compras <span>Rokbox</span></div>
    <nav>
      <a href="app.html">Início</a>
      <a href="nova-solicitacao.html">Nova solicitação</a>
      <a href="meus-pedidos.html">Meus pedidos</a>
      <a href="andamento.html">Andamento</a>
      ${ctx.admin ? '<a href="aprovacao.html">Aprovação</a>' : ""}
      ${ctx.admin ? '<a href="fornecedores.html">Fornecedores</a>' : ""}
      ${(ctx.admin || ctx.papel === 'compras_estilista') ? '<a href="colecoes.html">Coleções</a>' : ""}
      ${ctx.admin ? '<a href="usuarios.html">Usuários</a>' : ""}
    </nav>
    <div class="user">
      <span class="who">${ctx.perfil?.nome || ""} · ${nomePapel(ctx.papel)}</span>
      <button id="btn-sair" class="ghost">Sair</button>
    </div>`;
  const b = qs("#btn-sair");
  if (b) b.addEventListener("click", sair);
  // Faixa MODO TESTE em todas as telas (uma vez), logo abaixo do cabeçalho.
  if ((window.COMPRAS_CONFIG?.MODO_TESTE !== false) && !document.getElementById("modo-teste-faixa")) {
    const d = document.createElement("div");
    d.id = "modo-teste-faixa";
    d.className = "modo-teste";
    d.textContent = "⚠ MODO TESTE — nada vai para o Contas a Pagar";
    el.insertAdjacentElement("afterend", d);
  }
}
