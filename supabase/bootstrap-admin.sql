-- ============================================================================
-- BOOTSTRAP do primeiro admin — rodar UMA vez, DEPOIS do seu OK.
-- NÃO rodar agora. Depende da trava de segurança do sistema_dados estar aplicada.
--
-- Como a Edge Function exige um admin existente para criar outros usuários,
-- o primeiro admin precisa ser marcado manualmente. Este script:
--   1) marca app_metadata.papel = 'admin' na conta do admin (conta que já existe
--      no Auth, usada hoje no Gestão);
--   2) cria a linha correspondente em compras_perfis.
--
-- ATENÇÃO (decisão pendente): esta conta é a MESMA usada no Gestão. Gravar a
-- chave "papel" em app_metadata pode colidir se o Gestão também usar app_metadata.
-- Confirme comigo antes de rodar; se preferir, trocamos para uma chave com
-- prefixo (ex.: "compras_papel") em todo o projeto.
-- ============================================================================

-- >>> troque o e-mail se necessário <<<
-- (usando o e-mail do admin informado na sessão)
update auth.users
set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"papel":"admin"}'::jsonb
where email = 'financeirorokbox@gmail.com';

insert into public.compras_perfis (user_id, nome, papel, ativo)
select id, 'Administrador', 'admin', true
from auth.users
where email = 'financeirorokbox@gmail.com'
on conflict (user_id) do update set papel = 'admin', ativo = true;
