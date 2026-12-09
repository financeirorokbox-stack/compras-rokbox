-- B1: pedidos (1 fornecedor + 1 empresa) e parcelas. Nunca apaga (cancela).
-- RLS: só admin cria/edita; demais papéis não leem valores (consulta de andamento é via view na A2).

create table if not exists public.compras_pedidos (
  id                  uuid primary key default gen_random_uuid(),
  numero              text,
  fornecedor_id       uuid not null references public.compras_fornecedores(id),
  empresa             text not null check (empresa in ('Rk','Rokbox')),  -- nunca mistura empresas
  data_faturamento    date,                                              -- PREVISTA
  prazo_dias          integer[] not null default '{}',                   -- snapshot do fornecedor (ex.: 30,60,90)
  valor_total         numeric not null default 0,
  categoria_principal text,                                              -- _catPrincipalCompra (maior valor)
  rateio_grupos       jsonb not null default '[]',                       -- [{empresa,categoria,colecao,valor}]
  obs                 text,
  status              text not null default 'aberto' check (status in ('aberto','cancelado')),
  cancelado_em        timestamptz,
  motivo_cancelamento text,
  criado_por          uuid references auth.users(id),
  criado_em           timestamptz not null default now()
);
alter table public.compras_pedidos enable row level security;
drop policy if exists ped_sel_admin on public.compras_pedidos;
drop policy if exists ped_ins_admin on public.compras_pedidos;
drop policy if exists ped_upd_admin on public.compras_pedidos;
create policy ped_sel_admin on public.compras_pedidos for select to authenticated using (public.compras_e_admin());
create policy ped_ins_admin on public.compras_pedidos for insert to authenticated with check (public.compras_e_admin());
create policy ped_upd_admin on public.compras_pedidos for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_pedidos to authenticated;
grant select, insert, update, delete on public.compras_pedidos to service_role;
revoke truncate, trigger, references on public.compras_pedidos from anon, authenticated;

create table if not exists public.compras_pedido_parcelas (
  id            uuid primary key default gen_random_uuid(),
  pedido_id     uuid not null references public.compras_pedidos(id),
  numero        integer not null,     -- 1,2,3…
  total         integer not null,     -- nº de parcelas (p/ exibir 1/3)
  vencimento    date,
  valor         numeric not null,
  rateio        jsonb not null default '[]',  -- rateio desta parcela
  status        text not null default 'aberta' check (status in ('aberta','cancelada')),
  cancelada_em  timestamptz,
  motivo        text,
  criado_em     timestamptz not null default now()
);
alter table public.compras_pedido_parcelas enable row level security;
drop policy if exists parc_sel_admin on public.compras_pedido_parcelas;
drop policy if exists parc_ins_admin on public.compras_pedido_parcelas;
drop policy if exists parc_upd_admin on public.compras_pedido_parcelas;
create policy parc_sel_admin on public.compras_pedido_parcelas for select to authenticated using (public.compras_e_admin());
create policy parc_ins_admin on public.compras_pedido_parcelas for insert to authenticated with check (public.compras_e_admin());
create policy parc_upd_admin on public.compras_pedido_parcelas for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_pedido_parcelas to authenticated;
grant select, insert, update, delete on public.compras_pedido_parcelas to service_role;
revoke truncate, trigger, references on public.compras_pedido_parcelas from anon, authenticated;

-- liga o item ao pedido (a coluna pedido_id já existe em compras_itens)
alter table public.compras_itens drop constraint if exists compras_itens_pedido_fk;
alter table public.compras_itens add constraint compras_itens_pedido_fk
  foreign key (pedido_id) references public.compras_pedidos(id);
