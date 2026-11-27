# Compras Rokbox

Sistema de Compras da Rokbox (separado do Gestão). Site estático (GitHub Pages)
sobre o mesmo Supabase do Gestão. Veja [CLAUDE.md](CLAUDE.md) para as regras.

## Parte 1 — o que já existe (local, nada publicado)
- Login por e-mail/senha.
- Troca de senha obrigatória no primeiro acesso.
- Tela inicial por papel ("em construção").
- Tela **Usuários** (só admin): criar, mudar papel, ativar/desativar, resetar senha.
- Tabela `compras_perfis` + RLS (migration pronta, **não aplicada**).
- Edge Function `compras-usuarios` (pronta, **não publicada**).

### Papéis
- **Admin** = quem tem `role = 'admin'` no Gestão (já existe; nada é alterado nele).
- `compras_estilista`, `compras_producao`, `compras_solicitante` em
  `app_metadata.compras_papel` — chave separada, nunca mexe no `role` do Gestão.
- Um usuário do Gestão (ex.: vendas) pode ganhar `compras_solicitante` sem perder
  o acesso de hoje.

## Testar localmente
É HTML estático, mas precisa ser servido por HTTP (não abrir via `file://`):

```powershell
cd C:\Users\ROKBOX\compras-rokbox
python -m http.server 5500
```

Abra http://localhost:5500. O **login** carrega; criar/listar usuários só funciona
**depois** que a Edge Function e a tabela forem publicadas (com seu OK).

## Ordem de publicação (um passo por vez, cada um mostrado antes)
1. Aplicar `supabase/migrations/0001_compras_perfis.sql`.
2. Publicar a Edge Function `compras-usuarios` (verify_jwt = TRUE).
3. Publicar o site no GitHub Pages.
4. Só então criar o primeiro usuário de teste.
