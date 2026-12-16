-- Admin do Compras = app_metadata.compras_papel='admin' (específico do Compras),
-- NÃO o 'role' do Gestão/Painel. Nenhum 'role' é alterado.
-- (A Edge Function compras-usuarios v2 usa o mesmo gate e nunca atribui 'admin'.)
create or replace function public.compras_e_admin()
returns boolean language sql stable as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'compras_papel') = 'admin', false);
$$;

-- marca SÓ o meu usuário como compras_papel='admin' (merge; não toca no 'role')
update auth.users
set raw_app_meta_data = coalesce(raw_app_meta_data,'{}'::jsonb) || jsonb_build_object('compras_papel','admin')
where email = 'financeirorokbox@gmail.com';
