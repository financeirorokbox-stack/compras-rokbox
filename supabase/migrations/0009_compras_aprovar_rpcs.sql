-- 0009 (B2 backend). Só admin. Nunca grava na sistema_dados. MODO TESTE: número 'TESTE-N'.

create sequence if not exists public.compras_pedido_seq_teste start 1;

alter table public.compras_itens add column if not exists ajuste_original jsonb;
alter table public.compras_itens add column if not exists ajustado_na_aprovacao boolean not null default false;

create unique index if not exists compras_pedidos_numero_uk on public.compras_pedidos (numero);

-- 1) PREVIEW das parcelas (usa valores ajustados; não grava)
create or replace function public.compras_aprovar_preview(p_itens jsonb, p_data_fat date, p_prazo_dias int[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_total numeric:=0; v_n int; v_i int; v_acc numeric:=0; v_val numeric; v_venc date; v_out jsonb:='[]'; v_pass boolean:=false; e jsonb; q numeric; cu numeric; fr numeric; de numeric;
begin
  if not public.compras_e_admin() then raise exception 'Só admin.'; end if;
  if p_data_fat is null then raise exception 'Informe a data de faturamento.'; end if;
  if coalesce(array_length(p_prazo_dias,1),0) < 1 then raise exception 'Informe ao menos um prazo.'; end if;
  if exists (select 1 from unnest(p_prazo_dias) d where d < 0) then raise exception 'Prazo não pode ser negativo.'; end if;
  for e in select value from jsonb_array_elements(coalesce(p_itens,'[]'::jsonb)) loop
    q:=coalesce((e->>'qtd')::numeric,0); cu:=coalesce((e->>'custo_unit')::numeric,0); fr:=coalesce((e->>'frete')::numeric,0); de:=coalesce((e->>'desconto')::numeric,0);
    if q <= 0 then raise exception 'Quantidade deve ser maior que zero.'; end if;
    if cu < 0 then raise exception 'Custo unitário não pode ser negativo.'; end if;
    if de > q*cu+fr then raise exception 'Desconto maior que o valor do item.'; end if;
    v_total := v_total + round(q*cu + fr - de, 2);
  end loop;
  v_total := round(v_total,2);
  v_n := array_length(p_prazo_dias,1);
  for v_i in 1..v_n loop
    v_val := case when v_i<v_n then round(v_total/v_n,2) else round(v_total-v_acc,2) end;
    v_acc := v_acc + v_val;
    v_venc := p_data_fat + coalesce(p_prazo_dias[v_i],0);
    if v_venc < current_date then v_pass:=true; end if;
    v_out := v_out || jsonb_build_object('numero',v_i,'total',v_n,'vencimento',v_venc,'valor',v_val);
  end loop;
  return jsonb_build_object('total',v_total,'parcelas',v_out,'algum_vencimento_no_passado',v_pass);
end $$;

-- 2) APROVAR: trava os itens, aplica ajustes (guarda original), cria pedido + parcelas + rateio
create or replace function public.compras_aprovar(p_itens jsonb, p_empresa text, p_data_fat date, p_prazo_dias int[], p_numero text default null, p_obs text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[]; v_forn uuid; v_nforn int; v_falta text; v_total numeric; v_grupos jsonb; v_catprinc text;
  v_ped uuid; v_num text; v_n int; v_i int; v_acc numeric:=0; v_val numeric; v_venc date; v_admin uuid;
  v_ng int; v_rout jsonb; v_racc numeric; v_rval numeric; v_idx int; e jsonb; g jsonb; q numeric; cu numeric; fr numeric; de numeric;
begin
  if not public.compras_e_admin() then raise exception 'Só admin aprova.'; end if;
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

  v_num := coalesce(nullif(trim(p_numero),''), 'TESTE-'||nextval('public.compras_pedido_seq_teste')::text);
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

-- 3) RECUSAR (pede motivo; trava; nunca apaga)
create or replace function public.compras_recusar(p_item_ids uuid[], p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if not public.compras_e_admin() then raise exception 'Só admin.'; end if;
  if coalesce(trim(p_motivo),'')='' then raise exception 'Informe o motivo da recusa.'; end if;
  perform 1 from public.compras_itens where id=any(p_item_ids) for update;
  if exists (select 1 from public.compras_itens where id=any(p_item_ids) and (status<>'pendente' or pedido_id is not null)) then
    raise exception 'Algum item já não está pendente.'; end if;
  update public.compras_itens set status='recusado', motivo_recusa=p_motivo where id=any(p_item_ids) and status='pendente';
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok',true,'recusados',v_n);
end $$;

revoke all on function public.compras_aprovar_preview(jsonb,date,int[]) from public, anon;
revoke all on function public.compras_aprovar(jsonb,text,date,int[],text,text) from public, anon;
revoke all on function public.compras_recusar(uuid[],text) from public, anon;
grant execute on function public.compras_aprovar_preview(jsonb,date,int[]) to authenticated;
grant execute on function public.compras_aprovar(jsonb,text,date,int[],text,text) to authenticated;
grant execute on function public.compras_recusar(uuid[],text) to authenticated;
