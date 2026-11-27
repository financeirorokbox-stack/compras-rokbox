-- ============================================================================
-- Compras Rokbox — Parte 1
-- Tabela de perfis do sistema de Compras.  NÃO aplicar antes do seu OK.
-- Só cria objetos NOVOS com prefixo compras_. Não altera nada do Gestão.
--
-- Papéis:
--   ADMIN do Compras = quem tem app_metadata.role = 'admin' (chave do Gestão).
--     Este projeto apenas LÊ essa chave; nunca a escreve.
--   Papel de Compras fica em app_metadata.compras_papel e em compras_perfis.papel,
--     valores: compras_estilista | compras_producao | compras_solicitante.
-- ============================================================================

create table if not exists public.compras_perfis (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  nome       text not null,
  papel      text not null check (papel in (
               'compras_estilista',
               'compras_producao',
               'compras_solicitante'
             )),
  ativo      boolean not null default true,
  criado_em  timestamptz not null default now()
);

comment on table public.compras_perfis is
  'Perfis do sistema de Compras (Rokbox). Projeto separado do Gestão. Admin vem de app_metadata.role=admin.';

alter table public.compras_perfis enable row level security;

-- Helper: o chamador é admin? Lê a chave "role" do Gestão no JWT. Só leitura.
create or replace function public.compras_e_admin()
returns boolean
language sql
stable
as $$
  select coalesce(
    (auth.jwt() -> 'app_metadata' ->> 'role') = 'admin',
    false
  );
$$;

-- Leitura: cada um lê a SUA linha; admin lê todas.
drop policy if exists compras_perfis_sel_self  on public.compras_perfis;
drop policy if exists compras_perfis_sel_admin on public.compras_perfis;

create policy compras_perfis_sel_self on public.compras_perfis
  for select
  to authenticated
  using (user_id = auth.uid());

create policy compras_perfis_sel_admin on public.compras_perfis
  for select
  to authenticated
  using (public.compras_e_admin());

-- Escrita: NENHUMA policy para clientes.
-- Toda criação/edição passa pela Edge Function compras-usuarios (service_role),
-- que grava/atualiza SOMENTE app_metadata.compras_papel (nunca a chave "role").
