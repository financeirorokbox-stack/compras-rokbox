-- ============================================================================
-- Compras Rokbox — Parte 1 (correção de GRANTs de compras_perfis)
-- NÃO aplicar antes do seu OK. Só mexe na tabela NOVA public.compras_perfis.
--
-- Por quê:
--  - authenticated precisa de SELECT para as policies de leitura funcionarem
--    (a RLS filtra as linhas; sem GRANT SELECT, nada é retornado).
--  - service_role precisa de SELECT/INSERT/UPDATE/DELETE para a Edge Function
--    compras-usuarios conseguir ler e gravar.
--  - anon e authenticated não devem ter TRUNCATE/TRIGGER/REFERENCES (o app não usa).
-- ============================================================================

grant select on public.compras_perfis to authenticated;
grant select, insert, update, delete on public.compras_perfis to service_role;
revoke truncate, trigger, references on public.compras_perfis from anon, authenticated;
