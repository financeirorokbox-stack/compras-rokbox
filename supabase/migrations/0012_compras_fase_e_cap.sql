-- 0012: Fase E (hand-off CAP) + trava de numero em MODO TESTE + lock de itens enviados.
-- Nada sai do MODO TESTE. So objetos compras_.

-- ============ (A) MODO TESTE no banco (fonte da trava do servidor) ============
create table if not exists public.compras_config (
  id            boolean primary key default true check (id),
  modo_teste    boolean not null default true,
  atualizado_em timestamptz not null default now()
);
insert into public.compras_config (id, modo_teste) values (true, true)
  on conflict (id) do nothing;
alter table public.compras_config enable row level security;
drop policy if exists cfg_sel on public.compras_config;
drop policy if exists cfg_upd on public.compras_config;
create policy cfg_sel on public.compras_config for select to authenticated using (public.compras_e_admin());
create policy cfg_upd on public.compras_config for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, update on public.compras_config to authenticated;
grant select, insert, update on public.compras_config to service_role;
revoke truncate, trigger, references on public.compras_config from anon, authenticated;

create or replace function public.compras_modo_teste()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select modo_teste from public.compras_config where id = true), true);
$$;

-- ============ (B) colunas de controle do hand-off ============
alter table public.compras_pedidos
  add column if not exists enviado_cap_em timestamptz,
  add column if not exists cap_ref        text;

-- ============ (C) leitura para o Gestao (sem R$ aos nao-admins; exclui TESTE-%) ============
create or replace function public.compras_cap_listar()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_result jsonb;
begin
  if not public.compras_e_admin() then
    raise exception 'Acesso restrito ao administrador do Compras.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(p_obj order by p_obj->>'numero'), '[]'::jsonb) into v_result
  from (
    select jsonb_build_object(
      '_compraPedidoId', ped.id, 'numero', ped.numero, 'empresa', ped.empresa,
      'fornecedor', jsonb_build_object('id', f.id, 'nome', f.nome),
      'valor_total', ped.valor_total, 'categoria_principal', ped.categoria_principal,
      'rateio_grupos', ped.rateio_grupos, 'data_faturamento', ped.data_faturamento,
      'obs', ped.obs, 'qtd_itens', it.qtd_itens, 'colecoes', to_jsonb(it.colecoes),
      'parcelas', pcs.parcelas, 'nf', null
    ) as p_obj
    from public.compras_pedidos ped
    join public.compras_fornecedores f on f.id = ped.fornecedor_id
    cross join lateral (
      select count(*)::int as qtd_itens,
        coalesce(array_agg(distinct i.colecao) filter (where i.colecao is not null and i.colecao <> ''), '{}') as colecoes,
        bool_or(i.categoria is null or i.categoria = '' or i.colecao is null or i.colecao = '') as tem_incompleto
      from public.compras_itens i where i.pedido_id = ped.id and i.status <> 'cancelado'
    ) it
    cross join lateral (
      select coalesce(jsonb_agg(jsonb_build_object(
        'numero', pc.numero, 'total', pc.total, 'vencimento', pc.vencimento,
        'valor', pc.valor, 'rateio', pc.rateio, 'vencimento_previsto', true
      ) order by pc.numero) filter (where pc.status = 'aberta'), '[]'::jsonb) as parcelas
      from public.compras_pedido_parcelas pc where pc.pedido_id = ped.id
    ) pcs
    where ped.status = 'aberto' and ped.enviado_cap_em is null
      and ped.numero is not null and ped.numero not ilike 'TESTE-%'
      and it.qtd_itens > 0 and it.tem_incompleto = false
  ) q;
  return v_result;
end $$;

-- ============ (D) marcacao (ack) pos-lancamento ============
create or replace function public.compras_cap_marcar(p_ids uuid[], p_refs jsonb default '{}'::jsonb)
returns integer language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if not public.compras_e_admin() then
    raise exception 'Acesso restrito ao administrador do Compras.' using errcode = '42501'; end if;
  if p_ids is null or array_length(p_ids, 1) is null then return 0; end if;
  with upd as (
    update public.compras_pedidos ped
       set enviado_cap_em = now(), cap_ref = coalesce(p_refs ->> ped.id::text, ped.cap_ref)
     where ped.id = any(p_ids) and ped.status = 'aberto' and ped.enviado_cap_em is null
       and ped.numero is not null and ped.numero not ilike 'TESTE-%'
    returning ped.id
  ) select count(*)::int into v_n from upd;
  update public.compras_itens i set status = 'enviado_cap'
    from public.compras_pedidos ped
   where i.pedido_id = ped.id and ped.id = any(p_ids)
     and ped.enviado_cap_em is not null and i.status = 'aprovado';
  return v_n;
end $$;

-- ============ (E) trava pos-envio: pedido ============
create or replace function public.compras_pedido_lock_cap()
returns trigger language plpgsql as $$
begin
  if tg_op = 'DELETE' then
    if old.enviado_cap_em is not null then raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.'; end if;
    return old;
  end if;
  if old.enviado_cap_em is not null then
    if row(new.numero, new.fornecedor_id, new.empresa, new.data_faturamento, new.prazo_dias,
           new.valor_total, new.categoria_principal, new.rateio_grupos, new.obs, new.status,
           new.cancelado_em, new.motivo_cancelamento, new.enviado_cap_em)
       is distinct from
       row(old.numero, old.fornecedor_id, old.empresa, old.data_faturamento, old.prazo_dias,
           old.valor_total, old.categoria_principal, old.rateio_grupos, old.obs, old.status,
           old.cancelado_em, old.motivo_cancelamento, old.enviado_cap_em) then
      raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists compras_pedido_lock_cap_trg on public.compras_pedidos;
create trigger compras_pedido_lock_cap_trg before update or delete on public.compras_pedidos
  for each row execute function public.compras_pedido_lock_cap();

-- ============ (F) trava pos-envio: parcelas ============
create or replace function public.compras_parcela_lock_cap()
returns trigger language plpgsql as $$
declare v_sent timestamptz;
begin
  select enviado_cap_em into v_sent from public.compras_pedidos where id = coalesce(new.pedido_id, old.pedido_id);
  if v_sent is not null then raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.'; end if;
  return coalesce(new, old);
end $$;
drop trigger if exists compras_parcela_lock_cap_trg on public.compras_pedido_parcelas;
create trigger compras_parcela_lock_cap_trg before insert or update or delete on public.compras_pedido_parcelas
  for each row execute function public.compras_parcela_lock_cap();

-- ============ (G) guard de itens: + lock pos-envio (ajuste #2) ============
create or replace function public.compras_itens_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_sent timestamptz;
begin
  -- Lock pos-envio ao CAP: item de pedido ja enviado e imutavel (ate para admin),
  -- EXCETO a transicao aprovado->enviado_cap feita pelo compras_cap_marcar.
  if new.pedido_id is not null or old.pedido_id is not null then
    select enviado_cap_em into v_sent from public.compras_pedidos
      where id = coalesce(new.pedido_id, old.pedido_id);
    if v_sent is not null then
      if old.status = 'aprovado' and new.status = 'enviado_cap'
         and (to_jsonb(new) - 'status' - 'custo_total') is not distinct from (to_jsonb(old) - 'status' - 'custo_total') then
        return new; -- transicao permitida
      end if;
      raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.';
    end if;
  end if;

  if current_user <> 'authenticated' or public.compras_e_admin() then
    return new;
  end if;
  if not (old.status = 'pendente' and new.status in ('pendente','cancelado')) then
    raise exception 'Apenas admin pode alterar o status (de % para %)', old.status, new.status;
  end if;
  if new.pedido_id is distinct from old.pedido_id
     or new.data_faturamento is distinct from old.data_faturamento
     or new.prazo_dias is distinct from old.prazo_dias
     or new.motivo_recusa is distinct from old.motivo_recusa
     or new.solicitacao_id is distinct from old.solicitacao_id
     or new.criado_em is distinct from old.criado_em then
    raise exception 'Campos de aprovação só podem ser alterados pelo admin';
  end if;
  return new;
end $$;
-- trigger ja existe (compras_itens_guard_trg); replace da funcao basta.

-- ============ (H) compras_aprovar: trava de numero em MODO TESTE (ajuste #1) ============
create or replace function public.compras_aprovar(p_itens jsonb, p_empresa text, p_data_fat date, p_prazo_dias int[], p_numero text default null, p_obs text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[]; v_forn uuid; v_nforn int; v_falta text; v_total numeric; v_grupos jsonb; v_catprinc text;
  v_ped uuid; v_num text; v_n int; v_i int; v_acc numeric:=0; v_val numeric; v_venc date; v_admin uuid;
  v_ng int; v_rout jsonb; v_racc numeric; v_rval numeric; v_idx int; e jsonb; g jsonb; q numeric; cu numeric; fr numeric; de numeric;
begin
  if not public.compras_e_admin() then raise exception 'Só admin aprova.'; end if;
  -- MODO TESTE: numero e sempre TESTE-N automatico; nao aceita numero digitado
  if public.compras_modo_teste() and nullif(trim(p_numero),'') is not null then
    raise exception 'Em MODO TESTE o número do pedido é automático (TESTE-N). Não informe número.';
  end if;
  if p_empresa not in ('Rk','Rokbox') then raise exception 'Informe a empresa (Rk ou Rokbox).'; end if;
  if p_data_fat is null then raise exception 'Informe a data de faturamento.'; end if;
  if coalesce(array_length(p_prazo_dias,1),0) < 1 then raise exception 'Informe ao menos um prazo.'; end if;
  if exists (select 1 from unnest(p_prazo_dias) d where d < 0) then raise exception 'Prazo não pode ser negativo.'; end if;

  v_ids := (select array_agg((x->>'id')::uuid) from jsonb_array_elements(coalesce(p_itens,'[]'::jsonb)) x);
  if v_ids is null then raise exception 'Nenhum item selecionado.'; end if;

  for e in select value from jsonb_array_elements(p_itens) loop
    q:=coalesce((e->>'qtd')::numeric,0); cu:=coalesce((e->>'custo_unit')::numeric,0); fr:=coalesce((e->>'frete')::numeric,0); de:=coalesce((e->>'desconto')::numeric,0);
    if q <= 0 then raise exception 'Quantidade deve ser maior que zero.'; end if;
    if cu < 0 then raise exception 'Custo unitário não pode ser negativo.'; end if;
    if de > q*cu+fr then raise exception 'Desconto maior que o valor do item.'; end if;
  end loop;

  perform 1 from public.compras_itens where id = any(v_ids) for update;
  if (select count(*) from public.compras_itens where id = any(v_ids)) <> array_length(v_ids,1) then
    raise exception 'Item inexistente na seleção.'; end if;
  if exists (select 1 from public.compras_itens where id = any(v_ids) and (status <> 'pendente' or pedido_id is not null)) then
    raise exception 'Algum item já não está pendente (clique duplo/outra aba). Nada foi criado.'; end if;

  for e in select value from jsonb_array_elements(p_itens) loop
    update public.compras_itens ci set
      qtd=coalesce((e->>'qtd')::numeric,ci.qtd), custo_unit=coalesce((e->>'custo_unit')::numeric,ci.custo_unit),
      frete=coalesce((e->>'frete')::numeric,ci.frete), desconto=coalesce((e->>'desconto')::numeric,ci.desconto),
      ajuste_original = case when
          coalesce((e->>'qtd')::numeric,ci.qtd) is distinct from ci.qtd
       or coalesce((e->>'custo_unit')::numeric,ci.custo_unit) is distinct from ci.custo_unit
       or coalesce((e->>'frete')::numeric,ci.frete) is distinct from ci.frete
       or coalesce((e->>'desconto')::numeric,ci.desconto) is distinct from ci.desconto
        then coalesce(ci.ajuste_original, jsonb_build_object('qtd',ci.qtd,'custo_unit',ci.custo_unit,'frete',ci.frete,'desconto',ci.desconto))
        else ci.ajuste_original end,
      ajustado_na_aprovacao = ci.ajustado_na_aprovacao
       or coalesce((e->>'qtd')::numeric,ci.qtd) is distinct from ci.qtd
       or coalesce((e->>'custo_unit')::numeric,ci.custo_unit) is distinct from ci.custo_unit
       or coalesce((e->>'frete')::numeric,ci.frete) is distinct from ci.frete
       or coalesce((e->>'desconto')::numeric,ci.desconto) is distinct from ci.desconto
    where ci.id = (e->>'id')::uuid;
  end loop;

  if exists (select 1 from public.compras_itens where id=any(v_ids) and fornecedor_id is null) then
    raise exception 'Há item sem fornecedor vinculado — vincule antes.'; end if;
  select count(distinct fornecedor_id) into v_nforn from public.compras_itens where id=any(v_ids);
  if v_nforn > 1 then raise exception 'Selecione itens de um único fornecedor.'; end if;
  select fornecedor_id into v_forn from public.compras_itens where id=any(v_ids) limit 1;
  select string_agg(coalesce(insumo,'(item)'),', ') into v_falta from public.compras_itens where id=any(v_ids) and (categoria is null or colecao is null);
  if v_falta is not null then raise exception 'Faltam categoria/coleção em: %', v_falta; end if;

  v_admin := coalesce(auth.uid(), (select id from auth.users where (raw_app_meta_data->>'role')='admin' order by created_at limit 1));

  select jsonb_agg(jsonb_build_object('empresa',p_empresa,'categoria',categoria,'colecao',colecao,'valor',v) order by v desc), round(sum(v),2)
    into v_grupos, v_total
  from (select categoria, colecao, round(sum(custo_total),2) v from public.compras_itens where id=any(v_ids) group by categoria, colecao) z;
  if v_total is null or v_total <= 0 then raise exception 'Pedido com total zero.'; end if;
  select categoria into v_catprinc from (
    select (grp->>'categoria') categoria, sum((grp->>'valor')::numeric) tot
    from jsonb_array_elements(v_grupos) grp group by 1 order by 2 desc limit 1) z;

  -- Ajuste #1: TESTE-N so em MODO TESTE; fora dele, numero e obrigatorio
  if public.compras_modo_teste() then
    v_num := 'TESTE-'||nextval('public.compras_pedido_seq_teste')::text;
  else
    v_num := nullif(trim(p_numero),'');
    if v_num is null then raise exception 'Informe o número do pedido.'; end if;
  end if;
  if exists (select 1 from public.compras_pedidos where numero = v_num) then
    raise exception 'Número de pedido já existe: %', v_num; end if;

  insert into public.compras_pedidos (numero, fornecedor_id, empresa, data_faturamento, prazo_dias, valor_total, categoria_principal, rateio_grupos, obs, criado_por)
    values (v_num, v_forn, p_empresa, p_data_fat, p_prazo_dias, v_total, v_catprinc, v_grupos, p_obs, v_admin)
    returning id into v_ped;

  v_n := array_length(p_prazo_dias,1); v_ng := jsonb_array_length(v_grupos);
  for v_i in 1..v_n loop
    v_val := case when v_i<v_n then round(v_total/v_n,2) else round(v_total-v_acc,2) end;
    v_acc := v_acc + v_val;
    v_venc := p_data_fat + coalesce(p_prazo_dias[v_i],0);
    if v_ng <= 1 then v_rout := '[]'::jsonb;
    else
      v_rout := '[]'::jsonb; v_racc := 0;
      for v_idx in 0..v_ng-1 loop
        g := v_grupos -> v_idx;
        if v_idx < v_ng-1 then v_rval := round(v_val*(g->>'valor')::numeric/v_total,2); v_racc := v_racc+v_rval;
        else v_rval := round(v_val - v_racc,2); end if;
        v_rout := v_rout || jsonb_build_object('empresa',g->>'empresa','categoria',g->>'categoria','colecao',g->>'colecao','valor',v_rval);
      end loop;
    end if;
    insert into public.compras_pedido_parcelas (pedido_id, numero, total, vencimento, valor, rateio)
      values (v_ped, v_i, v_n, v_venc, v_val, v_rout);
  end loop;

  update public.compras_itens set status='aprovado', pedido_id=v_ped, empresa=p_empresa, data_faturamento=p_data_fat, prazo_dias=p_prazo_dias
    where id=any(v_ids);

  return jsonb_build_object('ok',true,'pedido',v_ped,'numero',v_num,'valor_total',v_total,'parcelas',v_n,'categoria_principal',v_catprinc);
end $$;

-- ============ (I) grants do hand-off ============
revoke all on function public.compras_cap_listar()               from public, anon;
revoke all on function public.compras_cap_marcar(uuid[], jsonb)  from public, anon;
grant execute on function public.compras_cap_listar()              to authenticated;
grant execute on function public.compras_cap_marcar(uuid[], jsonb) to authenticated;
