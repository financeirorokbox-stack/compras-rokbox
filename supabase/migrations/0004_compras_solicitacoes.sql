-- Compras Rokbox — Parte 2B/A1: solicitações, itens e categorias.
-- Só cria objetos NOVOS com prefixo compras_. Não altera nada do Gestão.
-- Reusa helpers compras_e_admin() e compras_usuario_ativo().

-- ======================= Categorias (lista fechada) =======================
create table if not exists public.compras_categorias (
  id        uuid primary key default gen_random_uuid(),
  nome      text not null unique,
  grupo     text not null check (grupo in ('CMV','PRODUTO ACABADO','CMV PL','CMV WL')),
  ativa     boolean not null default true,
  ordem     integer not null default 0,
  criado_em timestamptz not null default now()
);
alter table public.compras_categorias enable row level security;
drop policy if exists cat_sel_admin  on public.compras_categorias;
drop policy if exists cat_sel_ativos on public.compras_categorias;
drop policy if exists cat_ins_admin  on public.compras_categorias;
drop policy if exists cat_upd_admin  on public.compras_categorias;
create policy cat_sel_admin  on public.compras_categorias for select to authenticated using (public.compras_e_admin());
create policy cat_sel_ativos on public.compras_categorias for select to authenticated using (public.compras_usuario_ativo() and ativa = true);
create policy cat_ins_admin  on public.compras_categorias for insert to authenticated with check (public.compras_e_admin());
create policy cat_upd_admin  on public.compras_categorias for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_categorias to authenticated;
grant select, insert, update, delete on public.compras_categorias to service_role;
revoke truncate, trigger, references on public.compras_categorias from anon, authenticated;

-- Lista fechada = EXATAMENTE a do Gestão (texto idêntico, inclusive espaços em "SACOLAS/ EMBALAGENS/ CABIDES").
insert into public.compras_categorias (nome, grupo, ordem) values
('AVIAMENTOS','CMV',1),('BOJO','CMV',2),('CONSUMO','CMV',3),('CORTE','CMV',4),
('ENCAIXE','CMV',5),('ESTAMPARIA','CMV',6),('ETIQUETA E TAG','CMV',7),('MÃO DE OBRA','CMV',8),
('MEIAS','CMV',9),('MODELAGEM','CMV',10),('MODELISTA','CMV',11),('PILOTAGEM','CMV',12),
('PILOTO','CMV',13),('TECIDO','CMV',14),
('PRODUTO ACABADO','PRODUTO ACABADO',15),('SACOLAS/ EMBALAGENS/ CABIDES','PRODUTO ACABADO',16),
('MÃO DE OBRA PL','CMV PL',17),('TECIDO PL','CMV PL',18),('ESTAMPARIA PL','CMV PL',19),
('AVIAMENTOS PL','CMV PL',20),('PRODUTO ACABADO PL','CMV PL',21),
('MÃO DE OBRA WL','CMV WL',22),('TECIDO WL','CMV WL',23),('ESTAMPARIA WL','CMV WL',24),
('AVIAMENTOS WL','CMV WL',25),('PRODUTO ACABADO WL','CMV WL',26)
on conflict (nome) do nothing;

-- =========================== Solicitações =================================
create table if not exists public.compras_solicitacoes (
  id         uuid primary key default gen_random_uuid(),
  criado_por uuid not null references auth.users(id),
  criado_em  timestamptz not null default now(),
  origem     text not null default 'manual' check (origem in ('manual','planilha','migracao')),
  obs        text
);
alter table public.compras_solicitacoes enable row level security;
drop policy if exists sol_sel_admin on public.compras_solicitacoes;
drop policy if exists sol_sel_own   on public.compras_solicitacoes;
drop policy if exists sol_ins_own   on public.compras_solicitacoes;
drop policy if exists sol_upd_own   on public.compras_solicitacoes;
drop policy if exists sol_upd_admin on public.compras_solicitacoes;
create policy sol_sel_admin on public.compras_solicitacoes for select to authenticated using (public.compras_e_admin());
create policy sol_sel_own   on public.compras_solicitacoes for select to authenticated using (public.compras_usuario_ativo() and criado_por = auth.uid());
create policy sol_ins_own   on public.compras_solicitacoes for insert to authenticated with check (public.compras_usuario_ativo() and criado_por = auth.uid());
create policy sol_upd_own   on public.compras_solicitacoes for update to authenticated using (public.compras_usuario_ativo() and criado_por = auth.uid()) with check (criado_por = auth.uid());
create policy sol_upd_admin on public.compras_solicitacoes for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_solicitacoes to authenticated;
grant select, insert, update, delete on public.compras_solicitacoes to service_role;
revoke truncate, trigger, references on public.compras_solicitacoes from anon, authenticated;

-- ============================== Itens =====================================
create table if not exists public.compras_itens (
  id              uuid primary key default gen_random_uuid(),
  solicitacao_id  uuid not null references public.compras_solicitacoes(id) on delete cascade,
  empresa         text,
  categoria       text,
  colecao         text,
  fornecedor_id   uuid references public.compras_fornecedores(id),
  fornecedor_texto text,
  insumo          text,
  cor             text,
  qtd             numeric,
  unidade         text,
  custo_unit      numeric,
  frete           numeric not null default 0,
  desconto        numeric not null default 0,
  custo_total     numeric generated always as (coalesce(qtd,0)*coalesce(custo_unit,0)+coalesce(frete,0)-coalesce(desconto,0)) stored,
  data_limite     date,
  obs             text,
  status          text not null default 'pendente' check (status in ('pendente','aprovado','recusado','cancelado','faturado','enviado_cap')),
  motivo_recusa   text,
  data_faturamento date,
  prazo_dias      integer[],
  pedido_id       uuid,
  import_chave    text unique,
  criado_em       timestamptz not null default now()
);
alter table public.compras_itens enable row level security;
drop policy if exists item_sel_admin on public.compras_itens;
drop policy if exists item_sel_own   on public.compras_itens;
drop policy if exists item_ins_own   on public.compras_itens;
drop policy if exists item_upd_own   on public.compras_itens;
drop policy if exists item_upd_admin on public.compras_itens;
create policy item_sel_admin on public.compras_itens for select to authenticated using (public.compras_e_admin());
create policy item_sel_own on public.compras_itens for select to authenticated
  using (public.compras_usuario_ativo() and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()));
create policy item_ins_own on public.compras_itens for insert to authenticated
  with check (public.compras_usuario_ativo() and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()));
create policy item_upd_own on public.compras_itens for update to authenticated
  using (public.compras_usuario_ativo() and status = 'pendente' and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()))
  with check (exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()));
create policy item_upd_admin on public.compras_itens for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_itens to authenticated;
grant select, insert, update, delete on public.compras_itens to service_role;
revoke truncate, trigger, references on public.compras_itens from anon, authenticated;
