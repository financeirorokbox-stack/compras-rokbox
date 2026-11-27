# Compras Rokbox — regras do projeto

Sistema de **Compras** da Rokbox, **separado** do Gestão. Repositório próprio,
publicado no GitHub Pages (site estático). Usa o **mesmo** Supabase do Gestão
(projeto `xqpqweknlafgtvosqxia`), com login por e-mail e senha.

## Regras invioláveis
- **Nunca** alterar tabelas, policies ou Edge Functions que já existem do Gestão:
  `sistema_dados`, `acessos`, `historico`, `conferencia`, `bling-sync`.
  Este projeto **não lê nem grava** em `sistema_dados`.
- Tabelas deste projeto **sempre** começam com `compras_`.
- **Nunca** mostrar chaves secretas (service_role) nem senhas no código, no repo
  ou na tela. A única chave no front é a **publishable/anon** (pública, feita para
  o navegador).
- **Uma mudança por vez.** Mostrar ao dono **antes de publicar** qualquer coisa.
- **Nada é publicado sem OK** do dono (repo, GitHub Pages ou Edge Function).

## Papéis
- `admin` — o dono; vê e aprova tudo.
- `compras_estilista`
- `compras_producao`
- `compras_solicitante`

O papel fica em **dois lugares, sincronizados pela Edge Function**:
`compras_perfis.papel` (fonte da verdade / exibição) e `app_metadata.papel` no
Auth (usado em verificações de JWT e nas policies de RLS).

## Login e primeiro acesso
- Login por e-mail/senha (Supabase Auth).
- O admin cria o usuário com uma **senha inicial**.
- No **primeiro acesso** a pessoa é **obrigada a trocar a senha** (controlado por
  `user_metadata.senha_provisoria`, que o próprio usuário baixa ao trocar).
- **Desativar** um usuário **bloqueia o acesso** (ban no Auth + `ativo = false`),
  **não apaga** nada. Reativar remove o bloqueio.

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
supabase/bootstrap-admin.sql                   Marca o 1º admin (rodar depois)
```

## Segurança
- `compras_perfis` com **RLS**: cada um lê a sua linha; admin lê todas.
  Escrita só pela Edge Function `compras-usuarios` (service_role), que roda com
  `verify_jwt = TRUE` e **confere se quem chama é admin**.
- A service_role key fica **só** nas variáveis de ambiente da Edge Function.

## Pendências desta Parte 1 (aguardando OK)
- **Não** aplicar a migration, **não** criar usuários e **não** publicar a Edge
  Function antes de confirmar que a **trava de segurança do `sistema_dados`** foi
  aplicada (feita em outra conversa).
- Decisão aberta: usar a chave `papel` ou `compras_papel` no `app_metadata`, já
  que a conta é compartilhada com o Gestão.
