-- 0011_compras_avisos.sql
-- C2: alerta de pendentes novos. Nada de R$ sai daqui. Só objetos compras_.

-- 1) Marca de "já avisei este item" (null = nunca avisado)
alter table public.compras_itens
  add column if not exists avisado_em timestamptz;

-- 2) Lista pendentes novos (SEM valores em R$)
create or replace function public.compras_avisos_listar()
returns table (
  id          uuid,
  colecao     text,
  fornecedor  text,
  insumo      text,
  cor         text,
  qtd         numeric,
  unidade     text,
  quem_pediu  text,
  data_limite date
)
language sql
security definer
set search_path = public
as $$
  select
    ci.id,
    ci.colecao,
    coalesce(f.nome, ci.fornecedor_texto)                              as fornecedor,
    ci.insumo,
    ci.cor,
    ci.qtd,
    ci.unidade,
    case when s.origem = 'planilha' then 'Planilha'
         else coalesce(pf.nome, '—') end                              as quem_pediu,
    ci.data_limite
  from public.compras_itens ci
    left join public.compras_fornecedores f  on f.id = ci.fornecedor_id
    left join public.compras_solicitacoes s  on s.id = ci.solicitacao_id
    left join public.compras_perfis pf        on pf.user_id = s.criado_por
  where ci.status = 'pendente'
    and ci.avisado_em is null
  order by ci.colecao nulls last, fornecedor nulls last, ci.insumo nulls last;
$$;

-- 3) Marca como avisado (ack), só os que ainda são pendentes e sem aviso
create or replace function public.compras_avisos_marcar(p_ids uuid[])
returns integer
language sql
security definer
set search_path = public
as $$
  with upd as (
    update public.compras_itens
       set avisado_em = now()
     where id = any(p_ids)
       and status = 'pendente'
       and avisado_em is null
    returning 1
  )
  select count(*)::int from upd;
$$;

-- Grants: só service_role (a Edge Function). Ninguém mais.
revoke all on function public.compras_avisos_listar()        from public, anon, authenticated;
revoke all on function public.compras_avisos_marcar(uuid[])  from public, anon, authenticated;
grant execute on function public.compras_avisos_listar()       to service_role;
grant execute on function public.compras_avisos_marcar(uuid[]) to service_role;
