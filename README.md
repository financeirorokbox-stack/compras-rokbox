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

## Testar localmente
É só HTML estático, mas precisa ser servido por HTTP (não abrir via `file://`):

```powershell
cd C:\Users\ROKBOX\compras-rokbox
python -m http.server 5500
```

Abra http://localhost:5500 — o **login** carrega, mas criar/listar usuários só
funciona **depois** que a Edge Function e a tabela forem publicadas (com seu OK).

## Ordem de publicação (só após seu OK e a trava do sistema_dados)
1. Aplicar `supabase/migrations/0001_compras_perfis.sql`.
2. Publicar a Edge Function `compras-usuarios` (verify_jwt = TRUE).
3. Rodar `supabase/bootstrap-admin.sql` (marca o primeiro admin).
4. Publicar o site no GitHub Pages.
