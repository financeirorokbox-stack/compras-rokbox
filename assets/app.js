// Núcleo compartilhado do Compras Rokbox.
// Usa o mesmo Supabase do Gestão, mas só lê/grava tabelas com prefixo "compras_".
// NÃO toca em sistema_dados, acessos, historico, conferencia nem bling-sync.

const CFG = window.COMPRAS_CONFIG;

const sb = window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true },
});

const PAPEIS = {
  admin: "Administrador",
  compras_estilista: "Compras — Estilista",
  compras_producao: "Compras — Produção",
  compras_solicitante: "Compras — Solicitante",
};

// ---- Sessão / perfil ---------------------------------------------------

async function obterSessao() {
  const { data } = await sb.auth.getSession();
  return data.session || null;
}

async function obterPerfil() {
  // Lê APENAS a própria linha (ou todas, se admin) via RLS da tabela compras_perfis.
  const { data: { user } } = await sb.auth.getUser();
  if (!user) return null;
  const { data, error } = await sb
    .from("compras_perfis")
    .select("user_id, nome, papel, ativo, criado_em")
    .eq("user_id", user.id)
    .maybeSingle();
  if (error) {
    console.warn("Falha ao ler compras_perfis:", error.message);
    return null;
  }
  return data;
}

function papelDoToken(session) {
  // O papel também é gravado no app_metadata pela Edge Function (usado em verificações de JWT).
  return session?.user?.app_metadata?.papel || null;
}

function senhaProvisoria(session) {
  return session?.user?.user_metadata?.senha_provisoria === true;
}

// Protege uma página: exige login, conta ativa e, se preciso, troca de senha.
// opcoes.exigirAdmin = true bloqueia quem não for admin.
async function protegerPagina(opcoes = {}) {
  const session = await obterSessao();
  if (!session) {
    location.replace("index.html");
    return null;
  }
  if (senhaProvisoria(session) && !opcoes.permitirSenhaProvisoria) {
    location.replace("trocar-senha.html");
    return null;
  }
  const perfil = await obterPerfil();
  if (!perfil || perfil.ativo === false) {
    await sb.auth.signOut();
    location.replace("index.html?inativo=1");
    return null;
  }
  if (opcoes.exigirAdmin && perfil.papel !== "admin") {
    location.replace("app.html");
    return null;
  }
  return { session, perfil };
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
  if (!resp.ok) {
    throw new Error(corpo?.error || `Erro ${resp.status}`);
  }
  return corpo;
}

// ---- Utilidades de UI --------------------------------------------------

function qs(sel) { return document.querySelector(sel); }

function nomePapel(papel) { return PAPEIS[papel] || papel || "—"; }

function montarCabecalho(perfil, { mostrarUsuarios } = {}) {
  const el = qs("#topbar");
  if (!el) return;
  el.innerHTML = `
    <div class="brand">Compras <span>Rokbox</span></div>
    <nav>
      <a href="app.html">Início</a>
      ${mostrarUsuarios ? '<a href="usuarios.html">Usuários</a>' : ""}
    </nav>
    <div class="user">
      <span class="who">${perfil?.nome || ""} · ${nomePapel(perfil?.papel)}</span>
      <button id="btn-sair" class="ghost">Sair</button>
    </div>`;
  const b = qs("#btn-sair");
  if (b) b.addEventListener("click", sair);
}
