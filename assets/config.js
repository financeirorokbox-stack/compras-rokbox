// Configuração pública do Compras Rokbox.
// A chave abaixo é a PUBLISHABLE/ANON do Supabase: é feita para rodar no navegador.
// NÃO é segredo. Nenhuma chave secreta (service_role) deve ficar aqui.
window.COMPRAS_CONFIG = {
  SUPABASE_URL: "https://xqpqweknlafgtvosqxia.supabase.co",
  SUPABASE_PUBLISHABLE_KEY: "sb_publishable_kC9Gw5fDKP6vfKn0B2iRBw_v8Puy42e",
  // Nome da Edge Function que gerencia usuários (criada na Parte 1, publicada só após seu OK).
  EDGE_FUNCTION_USUARIOS: "compras-usuarios",
  // MODO TESTE: nada vai para o Contas a Pagar e número do pedido é SEMPRE TESTE-N
  // (não aceita número digitado). Virar para false só na virada (Fase M/E concluídas).
  MODO_TESTE: true,
};
