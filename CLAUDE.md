# Compras Rokbox — regras do projeto

Sistema de **Compras** da Rokbox, **separado** do Gestão. Repositório próprio,
publicado no GitHub Pages (site estático). Usa o **mesmo** Supabase do Gestão
(projeto `xqpqweknlafgtvosqxia`), com login por e-mail e senha.

## Regras invioláveis
- **Nunca** alterar tabelas, policies ou Edge Functions que já existem do Gestão:
  `sistema_dados`, `acessos`, `historico`, `conferencia`, `bling-sync`.
  Este projeto **não lê nem grava** em `sistema_dados`.
- **Nunca** escrever nem alterar a chave `role` do `app_metadata`. Ela é do Gestão
  e é ela que libera o `sistema_dados`. O Compras só **lê** essa chave.
- Tabelas deste projeto **sempre** começam com `compras_`.
- **Nunca** mostrar chaves secretas (service_role) nem senhas no código, no repo
  ou na tela. A única chave no front é a **publishable/anon** (pública).
- **Uma mudança por vez.** Mostrar ao dono **antes de publicar** qualquer coisa.
- **Nada é publicado sem OK** do dono (repo, GitHub Pages ou Edge Function).

## Papéis
- **Admin do Compras** = quem tem `app_metadata.role = 'admin'` (chave do Gestão).
  Não há papel "admin" no Compras; o admin vem do Gestão e já existe.
- Papel de Compras fica em `app_metadata.compras_papel` **e** em `compras_perfis.papel`:
  - `compras_estilista`
  - `compras_producao`
  - `compras_solicitante`

Assim um usuário do Gestão (ex.: `vendas`) pode ganhar `compras_solicitante`
**sem perder** o acesso de hoje: só ganha a chave `compras_papel`; o `role` fica intacto.

## Login e primeiro acesso
- Login por e-mail/senha (Supabase Auth).
- **Usuário novo**: o admin cria com uma **senha inicial**; no **primeiro acesso**
  a pessoa é **obrigada a trocar a senha** (flag `user_metadata.senha_provisoria`,
  que o próprio usuário baixa ao trocar).
- **Usuário que já tem login** (Gestão): é **vinculado** ao Compras sem trocar a
  senha e sem banir — mantém o acesso de hoje.
- **Desativar**:
  - conta só-Compras → bloqueia o login (ban no Auth) + `ativo = false`;
  - conta do Gestão → **não** bane; só marca `ativo = false` (perde o Compras,
    mantém o Gestão). Nenhum caso apaga dados.
- **Resetar senha**: só para contas só-Compras. Conta do Gestão é bloqueada
  (a senha é gerenciada no Gestão).

## Estrutura
```
index.html          Login
trocar-senha.html   Troca obrigatória no 1º acesso
app.html            Tela inicial por papel ("em construção")
usuarios.html       Tela Usuários (só admin)
assets/config.js    URL + chave publishable (pública)
assets/app.js       Sessão, RLS, guardas de papel, chamada à Edge Function
assets/styles.css
supabase/migrations/0001_compras_perfis.sql   Tabela + RLS (NÃO aplicado ainda)
supabase/functions/compras-usuarios/index.ts  Edge Function (NÃO publicada ainda)
```

## Segurança
- `compras_perfis` com **RLS**: cada um lê a sua linha; admin (role=admin) lê todas.
  Escrita só pela Edge Function `compras-usuarios` (service_role), que roda com
  `verify_jwt = TRUE`, confere se quem chama é admin e grava **apenas** `compras_papel`.
- A service_role key fica **só** nas variáveis que o Supabase injeta na Edge Function
  (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY`). Nunca no código.
- Versão do `supabase-js` **fixada** (`@2.45.4`) no import da função e no CDN do front.
- Ao **desativar** um usuário (inclusive conta do Gestão), a função **remove** a chave
  `compras_papel` do `app_metadata` (sem tocar no `role`); ao **reativar**, regrava
  `compras_papel` a partir de `compras_perfis.papel`.
- **Regra para as próximas partes:** toda policy das tabelas `compras_` confere
  `compras_perfis.ativo = true` (não basta ter `compras_papel`). Assim, desativar
  no `compras_perfis` corta o acesso mesmo que o JWT ainda não tenha expirado.

## Pendências desta Parte 1
- A trava do `sistema_dados` já está aplicada e confirmada (feita em outra conversa).
- Sem bootstrap: o admin já tem `role = 'admin'`; **não** se mexe no `app_metadata`
  do admin.
- Publicar **um passo por vez**, cada um mostrado antes:
  1. migration `0001_compras_perfis.sql`
  2. Edge Function `compras-usuarios` (verify_jwt = TRUE)
  3. GitHub Pages
  O **primeiro usuário de teste** só é criado depois de o dono ver as telas.

---

## STATUS — onde paramos (2026-11-27)

### Concluído
- **Parte 1** (login, papéis, `compras_perfis`, Edge Function `compras-usuarios`, GitHub Pages) — no ar.
- **Parte 2A-1**: tabelas `compras_fornecedores` e `compras_colecoes` (RLS + grants). Migration `0003_compras_cadastros.sql`.
  - `compras_usuario_ativo()`: helper que confere `compras_perfis.ativo = true`.
  - RLS: admin lê/edita tudo; demais papéis (ativos) só **leem os ativos**; INSERT/UPDATE só admin; **sem DELETE** (nunca apaga).
- **Parte 2A-2** (carga inicial): leitura única do `sistema_dados` (fornecedoresCompras, condicoesPagamento, compras, coleções).
  - **43 fornecedores** gravados (9 merges aplicados; prazo ligado pela condição; tipo inferido; `quem_pede` tecido→estilista). Os ~40 "só registro" (pessoas/serviços sem compras) **ficaram de fora** (são pagamentos do Contas a Pagar).
  - **104 coleções** (RK de `colecaoLancamento` + PL de `colecoesPL` + WL do texto livre das compras). `ativa = true` só para lançamento/compra nos últimos 90 dias; + 9 coleções mensais/PL ativadas a pedido. Hoje **31 ativas**.
- **Parte 2A-3**: telas admin `fornecedores.html` e `colecoes.html` (CRUD, nunca apaga), links no cabeçalho. **Publicadas no GitHub Pages.**

### Próximo (NÃO iniciado) — Parte 2A-4 em diante
- **`compras_solicitacoes`** (tabela + RLS + grants): empresa(Rk/Rokbox), categoria (lista fechada do Gestão), coleção, fornecedor (do cadastro), insumo/serviço, cor, qtd, unidade (tecido=kg, aviamento=un, editável), custo un., frete, desconto, custo total (calc), data limite, obs, quem pediu+quando (automático), origem=manual. Vários itens por solicitação.
- **Tela Solicitação** (multi-item "+ outro item") + **"Meus pedidos"** (cada um vê os seus, com status).
- **Tela Aprovação** (só admin): agrupada por coleção/fornecedor, filtros; informar **data de faturamento** → prazo do fornecedor (editável) → **parcelas iguais, centavos de sobra na última**; mostra vencimentos antes de confirmar; aprovar grava status/faturamento/prazo/vencimentos no item; recusar pede motivo; avisar vencimento no passado.
- **NADA vai pro Contas a Pagar** nesta parte (o Gestão busca os aprovados depois).
- Testes de RLS: solicitante não vê pedido alheio, não aprova, não lê `sistema_dados`; admin vê tudo.

### Regras de trabalho combinadas
- Migrations que **só criam tabelas `compras_`** (com RLS/grants) podem ser aplicadas direto, mostrando o resultado depois.
- Parar para conferência em 2 momentos: (1) dados antes de gravar; (2) telas antes de publicar.
- Parcelas: total dividido igualmente, **centavos de sobra na última**.

---

## STATUS 2 — retomada (2026-12-09)

Ordem acordada: **A1 → C1 → B → A2 → C2 → E → M → virada → D**.

### Feito
- **A1** (migration `0004_compras_solicitacoes.sql`): tabelas `compras_categorias` (26, lista fechada idêntica ao Gestão, com **"SACOLAS/ EMBALAGENS/ CABIDES"** com espaços), `compras_solicitacoes` (cabeçalho) e `compras_itens` (um item/linha; `custo_total` calculado; `import_chave` único p/ dedupe da planilha; status pendente/aprovado/recusado/cancelado/faturado/enviado_cap). RLS: admin tudo; dono vê/edita os seus (itens só enquanto `pendente`); **sem DELETE** (cancela). Grants sem TRUNCATE/TRIGGER/REFERENCES p/ anon/authenticated.

### Regras desta retomada (fixas)
- **MODO TESTE** até M+E conferidos: **nada aprovado no Compras vai pro Contas a Pagar**; as compras de verdade seguem no Gestão. Mostrar aviso "MODO TESTE" nas telas (a partir da A2).
- Compras **nunca grava** na `sistema_dados` (só leitura). Hand-off = Gestão **lê** `compras_para_cap` e marca via RPC. Dedupe por `_compraPedidoId`.
- Data de faturamento na aprovação é **prevista/editável**; quando a NF chega (D), vencimentos seguem as **duplicatas da NF**.
- Parcela paga/conciliada **nunca** é alterada/removida; muda-se **cancelando**; reparcelar só o **saldo em aberto** (regra v844 do Gestão).
- Consulta de andamento (qtd+status, **sem valores**) para todos os `compras_*` ativos — via view na A2.

### C1 (próximo, aguardando OK) — importação da planilha
- Ler `sistema_dados.planilhasCustoCompras` (só leitura), itens com **NECESSIDADE > 0** → inserir em `compras_itens` como `pendente`, `import_chave = planilha+ref+material`, `ON CONFLICT DO NOTHING`. Agendar via **pg_cron** (grátis) ou sob demanda. Mostrar como será antes de aplicar.

### Fase M (migração) — DE-PARA DE CATEGORIAS pendente (decidir antes de gravar)
Na chave `compras` do Gestão há categorias fora da lista / com grafia diferente. **Nada entra com categoria fora da lista.** Mostrar de-para para o dono decidir:
- **81** sem categoria (vazio)
- **49** em minúsculas: "Aviamentos", "Mão de Obra WL", "Aviamentos PL", "Aviamentos WL"
- **3** "MODELAGEM PL" (não existe na lista)
- **3** "Transfer"
- **3** "MATERIAL DE ESCRITÓRIO"
- **1** "Embalagem"

### Hand-off E — view `compras_para_cap` (campos a propor)
`_compraPedidoId`, categoria (obrigatória), coleção (obrigatória), empresa, fornecedor, NF, parcelas e vencimentos. Itens sem categoria+coleção **não entram** e ficam marcados.

### Fase M — IDENTIDADE e PREVALÊNCIA (anotado 2026-12-09; NÃO implementar ainda)
- **Identidade = `id` do item** (o mesmo que o Gestão usa no merge: `compras.push({id:p.id})`, `porId.get(p.id)`). No Compras isso é `compras_itens.import_chave`. Planilha=`plan_…`, manual=`cmp_…`.
- **A Fase M é UPSERT com o GESTÃO PREVALECENDO** (NÃO "do nothing"): quando o item já existe no Compras (mesma `import_chave`), os dados do **Gestão vencem** — `status`, `qtd`, valores, `pedido`, `NF`, `dataFatur`, `_compraPedidoId` etc. Motivo: um item pode estar **pendente** na cópia de teste (C1) e já **comprado/recebido** no Gestão; não pode reaparecer como pendente.
- Itens do Gestão com `"insumo - cor"` juntos entram com o **texto inteiro em `insumo`** (não separar).
- Gestão usa `_catDaSecaoPlanilha`, `deParaFornecedores` (chave do sistema_dados), `_colPLcasaNome`/`colecoesPL` — o C1 replica os mesmos; na Fase M reaproveitar.
- **Avisos (C2) na virada:** itens migrados do Gestão entram com `avisado_em = now()` (= já avisados), para o e-mail de pendentes **não disparar com todo o histórico** na Fase M. Só o que nascer pendente depois da virada dispara aviso.

### C1 — FEITO (2026-12-09)
- Migration `0006_compras_importar_planilha.sql`: coluna `aviso`; funções `compras_norm`, `compras_norm_col`, `compras_importar_planilha()` (SECURITY DEFINER, **só admin**, **só lê** sistema_dados). Identidade = `id` (import_chave); solicitação **preguiçosa** (sem delete); aviso "qtd nova" **acrescentado** (concat, sem repetir).
- Testado: 1ª rodada 9/9 inseridos (0 avisos; WALK FLEX em metros); 2ª rodada 0 inseridos (não duplica; sem solicitação vazia).
- **pg_cron: NÃO ligar ainda.** Quando ligar: criar `compras_importar_planilha_job()` (corpo igual, **sem** a checagem `compras_e_admin`), `revoke execute from public, anon, authenticated`, e `cron.schedule(...)`. A `compras_importar_planilha()` (com checagem admin) é a do **botão**.
- **Botão "Importar agora"** (tela admin) — ainda **NÃO** montado (MODO TESTE, nada publicado).

### B1/B2 — FEITO (2026-12-15)
- **B1** (`0008`): `compras_pedidos` (1 fornecedor + 1 empresa) + `compras_pedido_parcelas` (RLS **só admin**, nunca apaga); FK item→pedido. `0007`: `custo_total` arredondado a **2 casas**.
- **B2 backend** (`0009`): RPCs `compras_aprovar_preview` / `compras_aprovar` / `compras_recusar` (SECURITY DEFINER, só admin). Trava `for update` + exige pendente/sem pedido; ajuste de qtd/custo/frete/desconto na aprovação (guarda `ajuste_original`); parcelas iguais (centavos na última) + rateio por grupo igual ao Gestão; validações (data/ prazos/ qtd/ custo/ desconto/ total zero); número único.
- Testado: pedido **TESTE-1** (EXCIM, R$ 10.995,59, 2 parcelas 5497,80/5497,79, rateio 1 grupo); reaprovar → erro; recusar sem motivo → erro.
- **Nº do pedido em MODO TESTE = `TESTE-N`** (sequência `compras_pedido_seq_teste`). **Fase M / virada:** a sequência oficial começa em **(maior `_pedidoNum` do Gestão naquele dia + 1)**, lido do banco **na hora** — nunca número fixo. (Gestão já passou de 213; em 2026-12-15 estava em #219 e continua numerando.)
- **Tela `aprovacao.html`** — publicada (2026-12-15): agrupa por coleção/fornecedor, ajuste na hora, preview de vencimentos (alerta passado/fim de semana/feriado nacional + Carnaval + Corpus Christi), aprovar/recusar, lista de pedidos aprovados. MODO TESTE.
- **Fix Aprovação (2026-12-21):** modal travava porque `.modal` não rolava (tabela de parcelas + `#msg-ov` ficavam fora da tela). Correções: `.modal` ganhou `max-height: calc(100dvh-40px)` + `overflow-y:auto` (styles.css); preview/erro dão `scrollIntoView` e preview vazio avisa (nunca trava mudo); novo flag **`COMPRAS_CONFIG.MODO_TESTE`** (config.js) — em MODO TESTE o campo de número **some** e o pedido vai sempre `TESTE-N` (não aceita número digitado). Faixa MODO TESTE também passou a respeitar o flag (app.js). Testado no localhost (prazo 75/90/120). **Falta:** trava no servidor (recusar número digitado em MODO TESTE) — vai junto da migração 0012 (Fase E).

### Admin do Compras (2026-12-16) — corrigido
- **Admin do Compras = `app_metadata.compras_papel='admin'`** (NÃO o `role` do Gestão/Painel). `compras_e_admin()` (migration `0010`) e a **Edge Function `compras-usuarios` v2** usam esse gate.
- Só **a conta admin (o dono)** está marcada (`compras_papel='admin'`). O `+admin`/`+diretor` do Painel **não** são admin do Compras (testado: não aprovam, view devolve 0).
- A EF/telas **nunca** atribuem `compras_papel='admin'` (só os 3 compras_*); o admin do Compras **só se define por SQL**.
- Depois dessa mudança é preciso **logout/login** no Compras (JWT novo).
- Pendência menor: o *fallback* de `criado_por` em `compras_aprovar`/`compras_importar_planilha` (usado só sem sessão/cron, hoje desligado) ainda busca por `role='admin'` — alinhar para `compras_papel='admin'` quando ligar o cron.

### C2 — aviso de pendentes por e-mail (2026-12-16)
- **Migration `0011_compras_avisos`** (aplicada + arquivada): coluna `compras_itens.avisado_em timestamptz` (null = nunca avisado); funções `compras_avisos_listar()` (pendentes novos, **SEM R$**: coleção/fornecedor/insumo/cor/qtd/unidade/quem_pediu/data_limite + id) e `compras_avisos_marcar(uuid[])` (ack; só marca `pendente` e sem aviso). Ambas `SECURITY DEFINER`, `search_path=public`, **execute só `service_role`** (revogado de anon/authenticated/public).
- **Edge Function `compras-avisos` v1** (deploy, `verify_jwt=false`): segredo em header `x-compras-secret` conferido em **tempo constante** (SHA-256+XOR); **fail-closed** 503 sem `COMPRAS_AVISOS_SECRET`; só POST; só ações `listar`/`ack`; `ack` exige UUIDs, máx 500; catch não vaza (console.error + `{"error":"Erro interno."}`). Nunca retorna R$. Arquivo: `supabase/functions/compras-avisos/index.ts`. Smoke test: 503 sem segredo ✓.
- **Apps Script** `apps-script/compras-avisos.gs` (o usuário cola no script.google.com da conta admin): hora em hora, janela **8h–19h seg–sáb** (`America/Sao_Paulo`); `listar` → e-mail agrupado coleção/fornecedor → **ack só depois do envio OK** (lotes 500). Assunto "Compras Rokbox: N itens para aprovar" + link Aprovação. Script Properties: COMPRAS_AVISOS_URL / _SECRET / _TO / _APROVACAO_URL.
- **CONCLUÍDA (2026-12-16):** segredo posto no Supabase + Apps Script criado e `instalarGatilho` rodado (gatilho de hora em hora instalado). Teste fim a fim OK: e-mail chegou com os 2 pendentes (Nagoya e Multifresh), `avisado_em` preenchido às 17:40, 2ª rodada **não** reenviou (lista zero). Em produção de hora em hora, janela 8h–19h seg–sáb.

### E — hand-off para o Contas a Pagar (2026-12-22) — lado Compras FEITO
- **Migration `0012_compras_fase_e_cap`** (aplicada + arquivada). Só lado Compras; o consumidor no Gestão fica para outra conversa, com OK explícito.
- **Leitura `compras_cap_listar()`** (JSON, gate `compras_e_admin()`): por pedido `_compraPedidoId, numero, empresa, fornecedor{id,nome}, valor_total, categoria_principal, rateio_grupos, data_faturamento, obs, qtd_itens, colecoes[], parcelas[]` (cada parcela `vencimento_previsto=true`), `nf:null`. **Exclui `TESTE-%`** e pedidos com item sem categoria/coleção. **Sem R$ para não-admin** (gate recusa). `compras_cap_marcar(ids[],refs)` = ack (marca `enviado_cap_em`, itens `aprovado→enviado_cap`).
- **Trava pós-envio:** pedido e parcelas com `enviado_cap_em` preenchido ficam imutáveis (triggers); e **`compras_itens_guard` agora bloqueia qualquer UPDATE de item de pedido enviado** (até admin), exceto a transição `aprovado→enviado_cap` do próprio `compras_cap_marcar` (compara tudo menos `status` e `custo_total`). Cancelar/alterar depois de enviado: **pelo Gestão** (propagação de cancelamento fica p/ depois).
- **MODO TESTE no banco:** tabela `compras_config(modo_teste)` + `compras_modo_teste()` (fail-safe = true). `compras_aprovar`: em MODO TESTE recusa número digitado (sempre `TESTE-N`); **fora** do MODO TESTE, número vazio → erro "Informe o número do pedido" (sequência real = Fase M). **VIRADA = desligar em DOIS lugares:** `update compras_config set modo_teste=false` (servidor) **e** `MODO_TESTE:false` no `config.js` (front).
- **Testado (tudo com ROLLBACK):** T1 `listar` admin=`[]` (TESTE não vaza); T2 `+admin`→"Acesso restrito"; T3 renomeia TESTE-1→9999 → aparece (qtd_itens 7, colecoes, 2 parcelas, data_fat), `marcar=1`, item `aprovado→enviado_cap`, update de pedido/qtd do item → trava; T4a MODO TESTE + "12"→erro; T4b modo_teste=false + vazio→"Informe o número do pedido". Nada persistiu (conferido: TESTE-1 intacto, 0 enviado_cap).

### Futuro — NÃO fazer agora (anotado)
- **Aba separada "Mão de obra"** (combinado em 2026-11-27): romaneios das oficinas; cada peça com a **coleção/PL**; **grade por tamanho** (P/M/G…) preenchida pela produção. Fica para uma parte própria, depois de A2/E/M.
