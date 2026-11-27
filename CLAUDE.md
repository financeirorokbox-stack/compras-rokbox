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
