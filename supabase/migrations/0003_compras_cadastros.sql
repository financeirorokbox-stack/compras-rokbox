-- Compras Rokbox — Parte 2A: cadastros (fornecedores e coleções).
-- Só cria objetos NOVOS com prefixo compras_. Não altera nada do Gestão.

-- Helper: o usuário logado está ativo no Compras?
create or replace function public.compras_usuario_ativo()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.compras_perfis p
    where p.user_id = auth.uid() and p.ativo = true
  );
$$;

-- ============================ Fornecedores ============================
create table if not exists public.compras_fornecedores (
  id         uuid primary key default gen_random_uuid(),
  nome       text not null unique,
  apelidos   text[] not null default '{}',
  tipo       text,                               -- tecido, aviamento, mão de obra, embalagem, serviço…
  quem_pede  text not null default 'admin' check (quem_pede in ('admin','estilista')),
  prazo_dias integer[] not null default '{}',    -- ex.: {28,56,84}
  empresa    text,
  ativo      boolean not null default true,
  criado_em  timestamptz not null default now()
);

alter table public.compras_fornecedores enable row level security;

drop policy if exists forn_sel_admin  on public.compras_fornecedores;
drop policy if exists forn_sel_ativos on public.compras_fornecedores;
drop policy if exists forn_ins_admin  on public.compras_fornecedores;
drop policy if exists forn_upd_admin  on public.compras_fornecedores;

create policy forn_sel_admin  on public.compras_fornecedores for select to authenticated using (public.compras_e_admin());
create policy forn_sel_ativos on public.compras_fornecedores for select to authenticated using (public.compras_usuario_ativo() and ativo = true);
create policy forn_ins_admin  on public.compras_fornecedores for insert to authenticated with check (public.compras_e_admin());
create policy forn_upd_admin  on public.compras_fornecedores for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());

grant select, insert, update on public.compras_fornecedores to authenticated;
grant select, insert, update, delete on public.compras_fornecedores to service_role;
revoke truncate, trigger, references on public.compras_fornecedores from anon, authenticated;

-- ============================= Coleções ==============================
create table if not exists public.compras_colecoes (
  id        uuid primary key default gen_random_uuid(),
  nome      text not null unique,
  ativa     boolean not null default true,
  criado_em timestamptz not null default now()
);

alter table public.compras_colecoes enable row level security;

drop policy if exists col_sel_admin  on public.compras_colecoes;
drop policy if exists col_sel_ativos on public.compras_colecoes;
drop policy if exists col_ins_admin  on public.compras_colecoes;
drop policy if exists col_upd_admin  on public.compras_colecoes;

create policy col_sel_admin  on public.compras_colecoes for select to authenticated using (public.compras_e_admin());
create policy col_sel_ativos on public.compras_colecoes for select to authenticated using (public.compras_usuario_ativo() and ativa = true);
create policy col_ins_admin  on public.compras_colecoes for insert to authenticated with check (public.compras_e_admin());
create policy col_upd_admin  on public.compras_colecoes for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());

grant select, insert, update on public.compras_colecoes to authenticated;
grant select, insert, update, delete on public.compras_colecoes to service_role;
revoke truncate, trigger, references on public.compras_colecoes from anon, authenticated;
