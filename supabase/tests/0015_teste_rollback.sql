-- TESTE COM ROLLBACK da migração 0015 (Coleções + Budget).
-- Rodar no SQL Editor do Supabase. NÃO grava nada: começa em BEGIN e termina em ROLLBACK.
-- A saída aparece como a MENSAGEM DE ERRO do RAISE EXCEPTION final (uma linha por caso).
-- O erro é proposital: ele desfaz a transação. Nada é aplicado.

begin;

-- ===================== 0015 (aplicada só nesta transação) =====================
alter table public.compras_colecoes
  add column if not exists tipo text, add column if not exists mes text,
  add column if not exists cliente text, add column if not exists pedido text,
  add column if not exists nome_exibicao text, add column if not exists criado_por uuid references auth.users(id);
alter table public.compras_colecoes alter column nome drop not null;

alter table public.compras_colecoes alter column tipo set default 'legado';
update public.compras_colecoes
  set nome_exibicao = coalesce(nome_exibicao, nome), tipo = coalesce(tipo,'legado')
  where nome_exibicao is null or tipo is null;
alter table public.compras_colecoes alter column nome_exibicao set not null;
alter table public.compras_colecoes alter column tipo          set not null;

alter table public.compras_colecoes drop constraint if exists compras_colecoes_tipo_check;
alter table public.compras_colecoes add constraint compras_colecoes_tipo_check check (tipo in ('rokbox','pl','wl','legado'));
alter table public.compras_colecoes drop constraint if exists compras_colecoes_campos_check;
alter table public.compras_colecoes add constraint compras_colecoes_campos_check check (
  tipo='legado' or (tipo='rokbox' and nullif(btrim(mes),'') is not null)
  or (tipo in ('pl','wl') and nullif(btrim(cliente),'') is not null and nullif(btrim(pedido),'') is not null));
create unique index if not exists compras_colecoes_nome_exib_uidx on public.compras_colecoes (lower(nome_exibicao));

create table if not exists public.compras_colecoes_budget (
  colecao_id uuid primary key references public.compras_colecoes(id) on delete cascade,
  valor numeric not null default 0 check (valor >= 0),
  atualizado_em timestamptz not null default now(), atualizado_por uuid references auth.users(id));
alter table public.compras_colecoes_budget enable row level security;
drop policy if exists colbud_sel on public.compras_colecoes_budget;
drop policy if exists colbud_ins on public.compras_colecoes_budget;
drop policy if exists colbud_upd on public.compras_colecoes_budget;
create policy colbud_sel on public.compras_colecoes_budget for select to authenticated using (public.compras_e_admin());
create policy colbud_ins on public.compras_colecoes_budget for insert to authenticated with check (public.compras_e_admin());
create policy colbud_upd on public.compras_colecoes_budget for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_colecoes_budget to authenticated;

alter table public.compras_itens   add column if not exists colecao_id uuid references public.compras_colecoes(id);
alter table public.compras_pedidos  add column if not exists colecao_id uuid references public.compras_colecoes(id);

-- texto colecao do item = nome_exibicao quando há colecao_id (itens antigos ficam como estão)
create or replace function public.compras_item_colecao_txt()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.colecao_id is not null then
    select nome_exibicao into new.colecao from public.compras_colecoes where id = new.colecao_id;
  end if;
  return new;
end $$;
drop trigger if exists compras_item_colecao_txt_trg on public.compras_itens;
create trigger compras_item_colecao_txt_trg before insert or update of colecao_id, colecao on public.compras_itens
  for each row execute function public.compras_item_colecao_txt();

create or replace function public.compras_colecao_nome(p_tipo text, p_nome text, p_mes text, p_cliente text, p_pedido text)
returns text language sql immutable as $$
  select case p_tipo
    when 'rokbox' then btrim('Coleção ' || coalesce(nullif(btrim(p_nome),'') || ' ', '') || btrim(coalesce(p_mes,'')))
    when 'pl'     then 'PL ' || btrim(coalesce(p_cliente,'')) || ' pedido ' || btrim(coalesce(p_pedido,''))
    when 'wl'     then 'WL ' || btrim(coalesce(p_cliente,'')) || ' pedido ' || btrim(coalesce(p_pedido,''))
  end; $$;

create or replace function public.compras_colecao_salvar(
  p_tipo text, p_nome text default null, p_mes text default null, p_cliente text default null,
  p_pedido text default null, p_budget numeric default null, p_ativa boolean default true, p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_exib text; v_id uuid; v_admin uuid;
begin
  if not public.compras_e_admin() then raise exception 'Apenas admin cadastra coleções.' using errcode='42501'; end if;
  if p_tipo not in ('rokbox','pl','wl') then raise exception 'Tipo inválido (rokbox, pl ou wl).'; end if;
  if p_tipo='rokbox' and nullif(btrim(p_mes),'') is null then raise exception 'Coleção Rokbox exige o mês.'; end if;
  if p_tipo in ('pl','wl') and (nullif(btrim(p_cliente),'') is null or nullif(btrim(p_pedido),'') is null) then
    raise exception 'Coleção % exige cliente e número do pedido.', upper(p_tipo); end if;
  if p_budget is not null and p_budget < 0 then raise exception 'Budget não pode ser negativo.'; end if;
  v_exib := public.compras_colecao_nome(p_tipo, p_nome, p_mes, p_cliente, p_pedido);
  if nullif(btrim(v_exib),'') is null then raise exception 'Nome da coleção vazio.'; end if;
  if exists (select 1 from public.compras_colecoes where lower(nome_exibicao)=lower(v_exib) and (p_id is null or id <> p_id)) then
    raise exception 'Já existe uma coleção com esse nome: %', v_exib; end if;
  v_admin := auth.uid();
  if p_id is null then
    insert into public.compras_colecoes (nome, tipo, mes, cliente, pedido, nome_exibicao, ativa, criado_por)
      values (nullif(btrim(p_nome),''), p_tipo, nullif(btrim(p_mes),''), nullif(btrim(p_cliente),''),
              nullif(btrim(p_pedido),''), v_exib, coalesce(p_ativa,true), v_admin) returning id into v_id;
  else
    update public.compras_colecoes set nome=nullif(btrim(p_nome),''), tipo=p_tipo, mes=nullif(btrim(p_mes),''),
      cliente=nullif(btrim(p_cliente),''), pedido=nullif(btrim(p_pedido),''), nome_exibicao=v_exib, ativa=coalesce(p_ativa,true)
      where id=p_id returning id into v_id;
    if v_id is null then raise exception 'Coleção não encontrada.'; end if;
  end if;
  if p_budget is not null then
    insert into public.compras_colecoes_budget (colecao_id, valor, atualizado_por) values (v_id, p_budget, v_admin)
      on conflict (colecao_id) do update set valor=excluded.valor, atualizado_em=now(), atualizado_por=excluded.atualizado_por;
  end if;
  return jsonb_build_object('ok',true,'id',v_id,'nome_exibicao',v_exib);
end $$;

create or replace function public.compras_colecoes_gasto()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.compras_e_admin() then raise exception 'Acesso restrito ao administrador do Compras.' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('colecao_id',c.id,'nome',c.nome_exibicao,'tipo',c.tipo,'ativa',c.ativa,
    'budget',coalesce(b.valor,0),'gasto',coalesce(g.gasto,0),
    'pct', case when coalesce(b.valor,0)>0 then round(coalesce(g.gasto,0)*100/b.valor,1) else null end) order by c.nome_exibicao), '[]'::jsonb) into v
  from public.compras_colecoes c
  left join public.compras_colecoes_budget b on b.colecao_id=c.id
  left join lateral (select sum(p.valor_total) gasto from public.compras_pedidos p where p.colecao_id=c.id and p.status<>'cancelado') g on true
  where c.tipo in ('rokbox','pl','wl');
  return v;
end $$;

create or replace function public.compras_pedido_lock_cap() returns trigger language plpgsql as $$
begin
  if tg_op='DELETE' then if old.enviado_cap_em is not null then raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.'; end if; return old; end if;
  if old.enviado_cap_em is not null then
    if row(new.numero,new.fornecedor_id,new.empresa,new.data_faturamento,new.prazo_dias,new.valor_total,new.categoria_principal,new.rateio_grupos,new.obs,new.status,new.cancelado_em,new.motivo_cancelamento,new.enviado_cap_em,new.colecao_id)
       is distinct from
       row(old.numero,old.fornecedor_id,old.empresa,old.data_faturamento,old.prazo_dias,old.valor_total,old.categoria_principal,old.rateio_grupos,old.obs,old.status,old.cancelado_em,old.motivo_cancelamento,old.enviado_cap_em,old.colecao_id) then
      raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.'; end if;
  end if; return new;
end $$;

-- trava pós-envio do ITEM (recriada idêntica à 0012; a comparação da linha inteira cobre colecao_id e colecao)
create or replace function public.compras_itens_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_sent timestamptz;
begin
  if new.pedido_id is not null or old.pedido_id is not null then
    select enviado_cap_em into v_sent from public.compras_pedidos where id = coalesce(new.pedido_id, old.pedido_id);
    if v_sent is not null then
      if old.status = 'aprovado' and new.status = 'enviado_cap'
         and (to_jsonb(new) - 'status' - 'custo_total') is not distinct from (to_jsonb(old) - 'status' - 'custo_total') then
        return new;
      end if;
      raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.';
    end if;
  end if;
  if current_user <> 'authenticated' or public.compras_e_admin() then return new; end if;
  if not (old.status = 'pendente' and new.status in ('pendente','cancelado')) then
    raise exception 'Apenas admin pode alterar o status (de % para %)', old.status, new.status; end if;
  if new.pedido_id is distinct from old.pedido_id or new.data_faturamento is distinct from old.data_faturamento
     or new.prazo_dias is distinct from old.prazo_dias or new.motivo_recusa is distinct from old.motivo_recusa
     or new.solicitacao_id is distinct from old.solicitacao_id or new.criado_em is distinct from old.criado_em then
    raise exception 'Campos de aprovação só podem ser alterados pelo admin'; end if;
  return new;
end $$;

create or replace function public.compras_aprovar(p_itens jsonb, p_empresa text, p_data_fat date, p_prazo_dias integer[], p_numero text DEFAULT NULL::text, p_obs text DEFAULT NULL::text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare
  v_ids uuid[]; v_forn uuid; v_nforn int; v_falta text; v_total numeric; v_grupos jsonb; v_catprinc text;
  v_ped uuid; v_num text; v_n int; v_i int; v_acc numeric:=0; v_val numeric; v_venc date; v_admin uuid;
  v_ng int; v_rout jsonb; v_racc numeric; v_rval numeric; v_idx int; e jsonb; g jsonb; q numeric; cu numeric; fr numeric; de numeric;
  v_tipo text; v_colecao uuid; v_ncol int;
begin
  if not public.compras_e_admin() then raise exception 'Só admin aprova.'; end if;
  if public.compras_modo_teste() and nullif(trim(p_numero),'') is not null then raise exception 'Em MODO TESTE o número do pedido é automático (TESTE-N). Não informe número.'; end if;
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
  if (select count(*) from public.compras_itens where id = any(v_ids)) <> array_length(v_ids,1) then raise exception 'Item inexistente na seleção.'; end if;
  if exists (select 1 from public.compras_itens where id = any(v_ids) and (status <> 'pendente' or pedido_id is not null)) then raise exception 'Algum item já não está pendente.'; end if;
  if exists (select 1 from public.compras_itens where id=any(v_ids) and fornecedor_id is null) then raise exception 'Há item sem fornecedor vinculado — vincule antes.'; end if;
  select count(distinct fornecedor_id) into v_nforn from public.compras_itens where id=any(v_ids);
  if v_nforn > 1 then raise exception 'Selecione itens de um único fornecedor.'; end if;
  select fornecedor_id into v_forn from public.compras_itens where id=any(v_ids) limit 1;
  if (select count(distinct coalesce(cat.tipo,'producao')) from public.compras_itens ci left join public.compras_categorias cat on cat.nome=ci.categoria where ci.id=any(v_ids)) > 1 then
    raise exception 'Não misture compras de produção e compras gerais no mesmo pedido.'; end if;
  select coalesce(max(cat.tipo),'producao') into v_tipo from public.compras_itens ci left join public.compras_categorias cat on cat.nome=ci.categoria where ci.id=any(v_ids);
  if v_tipo='geral' and exists (select 1 from public.compras_itens where id=any(v_ids) and colecao_id is not null) then raise exception 'Compras gerais não usam coleção.'; end if;
  select string_agg(coalesce(ci.insumo,'(item)'),', ') into v_falta from public.compras_itens ci left join public.compras_categorias cat on cat.nome=ci.categoria
    where ci.id=any(v_ids) and (ci.categoria is null or (ci.colecao_id is null and coalesce(cat.tipo,'producao')='producao'));
  if v_falta is not null then raise exception 'Faltam categoria/coleção em: %', v_falta; end if;
  if v_tipo='producao' then
    select count(distinct colecao_id) into v_ncol from public.compras_itens where id=any(v_ids);
    if v_ncol > 1 then raise exception 'Selecione itens de uma única coleção.'; end if;
    select colecao_id into v_colecao from public.compras_itens where id=any(v_ids) limit 1;
  else v_colecao := null; end if;
  v_admin := coalesce(auth.uid(), (select id from auth.users where (raw_app_meta_data->>'role')='admin' order by created_at limit 1));
  select jsonb_agg(jsonb_build_object('empresa',p_empresa,'categoria',categoria,'colecao',colecao,'valor',v) order by v desc), round(sum(v),2) into v_grupos, v_total
    from (select categoria, colecao, round(sum(custo_total),2) v from public.compras_itens where id=any(v_ids) group by categoria, colecao) z;
  if v_total is null or v_total <= 0 then raise exception 'Pedido com total zero.'; end if;
  select categoria into v_catprinc from (select (grp->>'categoria') categoria, sum((grp->>'valor')::numeric) tot from jsonb_array_elements(v_grupos) grp group by 1 order by 2 desc limit 1) z;
  if public.compras_modo_teste() then v_num := 'TESTE-'||nextval('public.compras_pedido_seq_teste')::text;
  else v_num := nullif(trim(p_numero),''); if v_num is null then raise exception 'Informe o número do pedido.'; end if; end if;
  if exists (select 1 from public.compras_pedidos where numero=v_num) then raise exception 'Número de pedido já existe: %', v_num; end if;
  insert into public.compras_pedidos (numero,fornecedor_id,empresa,data_faturamento,prazo_dias,valor_total,categoria_principal,rateio_grupos,obs,criado_por,colecao_id)
    values (v_num,v_forn,p_empresa,p_data_fat,p_prazo_dias,v_total,v_catprinc,v_grupos,p_obs,v_admin,v_colecao) returning id into v_ped;
  v_n := array_length(p_prazo_dias,1); v_ng := jsonb_array_length(v_grupos);
  for v_i in 1..v_n loop
    v_val := case when v_i<v_n then round(v_total/v_n,2) else round(v_total-v_acc,2) end; v_acc := v_acc+v_val; v_venc := p_data_fat + coalesce(p_prazo_dias[v_i],0);
    if v_ng <= 1 then v_rout := '[]'::jsonb; else v_rout := '[]'::jsonb; v_racc := 0;
      for v_idx in 0..v_ng-1 loop g := v_grupos -> v_idx;
        if v_idx < v_ng-1 then v_rval := round(v_val*(g->>'valor')::numeric/v_total,2); v_racc := v_racc+v_rval; else v_rval := round(v_val-v_racc,2); end if;
        v_rout := v_rout || jsonb_build_object('empresa',g->>'empresa','categoria',g->>'categoria','colecao',g->>'colecao','valor',v_rval);
      end loop; end if;
    insert into public.compras_pedido_parcelas (pedido_id,numero,total,vencimento,valor,rateio) values (v_ped,v_i,v_n,v_venc,v_val,v_rout);
  end loop;
  update public.compras_itens set status='aprovado', pedido_id=v_ped, empresa=p_empresa, data_faturamento=p_data_fat, prazo_dias=p_prazo_dias where id=any(v_ids);
  return jsonb_build_object('ok',true,'pedido',v_ped,'numero',v_num,'valor_total',v_total,'parcelas',v_n,'categoria_principal',v_catprinc,'colecao_id',v_colecao);
end $function$;

create or replace function public.compras_cap_listar()
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare v_result jsonb;
begin
  if not public.compras_e_admin() then raise exception 'Acesso restrito ao administrador do Compras.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(p_obj order by p_obj->>'numero'), '[]'::jsonb) into v_result
  from (
    select jsonb_build_object(
      '_compraPedidoId', ped.id, 'numero', ped.numero, 'empresa', ped.empresa,
      'fornecedor', jsonb_build_object('id', f.id, 'nome', f.nome),
      'valor_total', ped.valor_total, 'categoria_principal', ped.categoria_principal, 'tipo', it.tipo,
      'colecao', coalesce((select c.nome_exibicao from public.compras_colecoes c where c.id = ped.colecao_id), nullif(array_to_string(it.colecoes, ', '), '')),
      'colecao_id', ped.colecao_id,
      'rateio_grupos', ped.rateio_grupos, 'data_faturamento', ped.data_faturamento,
      'obs', ped.obs, 'qtd_itens', it.qtd_itens, 'colecoes', to_jsonb(it.colecoes), 'parcelas', pcs.parcelas, 'nf', null
    ) as p_obj
    from public.compras_pedidos ped
    join public.compras_fornecedores f on f.id = ped.fornecedor_id
    cross join lateral (
      select count(*)::int as qtd_itens,
        coalesce(array_agg(distinct i.colecao) filter (where i.colecao is not null and i.colecao <> ''), '{}') as colecoes,
        bool_or(i.categoria is null or i.categoria = '' or ((i.colecao is null or i.colecao = '') and i.colecao_id is null and coalesce(cat.tipo,'producao')='producao')) as tem_incompleto,
        max(coalesce(cat.tipo,'producao')) as tipo
      from public.compras_itens i left join public.compras_categorias cat on cat.nome = i.categoria
      where i.pedido_id = ped.id and i.status <> 'cancelado'
    ) it
    cross join lateral (
      select coalesce(jsonb_agg(jsonb_build_object('numero', pc.numero, 'total', pc.total, 'vencimento', pc.vencimento,
        'valor', pc.valor, 'rateio', pc.rateio, 'vencimento_previsto', true) order by pc.numero) filter (where pc.status = 'aberta'), '[]'::jsonb) as parcelas
      from public.compras_pedido_parcelas pc where pc.pedido_id = ped.id
    ) pcs
    where ped.status = 'aberto' and ped.enviado_cap_em is null and ped.numero is not null and ped.numero not ilike 'TESTE-%'
      and it.qtd_itens > 0 and it.tem_incompleto = false
  ) q;
  return v_result;
end $function$;

-- ===================== CASOS DE TESTE (saída no RAISE EXCEPTION final) =====================
do $$
declare v_forn uuid; v_sol uuid; v_it uuid; v_it_4b uuid; v_res jsonb; r jsonb;
  v_col_rk uuid; v_col_pl uuid; v_ped_prod uuid; v_ped9999 uuid;
  v_gasto jsonb; v_rk text; v_bud int; v_txt text; v_rateio_col text; v_cap_col text;
  v_leg_total int; v_leg_ativas int; v_leg_renamed int; v_leg_natipo int;
  v_snap0 text; v_cid0 int; v_snap1 text; v_cid1 int;
  v_out text := E'\n';
begin
  perform set_config('request.jwt.claims','{"sub":"b429c361-45e3-4c86-b0e5-2b8d6969d506","app_metadata":{"compras_papel":"admin"}}',true);
  select id into v_forn from public.compras_fornecedores limit 1;

  -- snapshot dos 9 itens antigos (texto livre) ANTES de tudo
  select md5(coalesce(string_agg(coalesce(colecao,'∅'),'|' order by id),'')), count(*) filter (where colecao_id is not null)
    into v_snap0, v_cid0 from public.compras_itens where import_chave like 'plan_%';

  select count(*) filter (where tipo='legado'), count(*) filter (where tipo='legado' and ativa),
         count(*) filter (where tipo='legado' and nome_exibicao is distinct from nome),
         count(*) filter (where tipo not in ('legado','rokbox','pl','wl'))
    into v_leg_total, v_leg_ativas, v_leg_renamed, v_leg_natipo from public.compras_colecoes;
  v_out := v_out || format('LEGADAS  total=%s (esp 104) | ativas=%s (esp 31) | renomeadas=%s (esp 0) | tipo_invalido=%s (esp 0)', v_leg_total, v_leg_ativas, v_leg_renamed, v_leg_natipo) || E'\n';

  r:=public.compras_colecao_salvar('rokbox','Orla','Dezembro 2026',null,null,50000); v_col_rk:=(r->>'id')::uuid;
  v_out := v_out || 'CASO 1a  rokbox         -> "'||(r->>'nome_exibicao')||'"  (esp: Coleção Orla Dezembro 2026)'||E'\n';
  r:=public.compras_colecao_salvar('pl',null,null,'Packety','467'); v_col_pl:=(r->>'id')::uuid;
  v_out := v_out || 'CASO 1b  pl             -> "'||(r->>'nome_exibicao')||'"  (esp: PL Packety pedido 467)'||E'\n';
  r:=public.compras_colecao_salvar('wl',null,null,'Studio','21');
  v_out := v_out || 'CASO 1c  wl             -> "'||(r->>'nome_exibicao')||'"  (esp: WL Studio pedido 21)'||E'\n';
  r:=public.compras_colecao_salvar('rokbox',null,'Dezembro 2026',null,null);
  v_out := v_out || 'CASO 1d  rokbox s/ nome -> "'||(r->>'nome_exibicao')||'"  (esp: Coleção Dezembro 2026)'||E'\n';

  begin r:=public.compras_colecao_salvar('pl',null,null,'packety','467'); v_out := v_out || 'CASO 2   nome duplicado -> CRIOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 2   nome duplicado -> BARRADO: '||sqlerrm||E'\n'; end;

  insert into public.compras_solicitacoes(criado_por,origem) values ('b429c361-45e3-4c86-b0e5-2b8d6969d506','manual') returning id into v_sol;
  insert into public.compras_itens(solicitacao_id,categoria,colecao_id,fornecedor_id,insumo,qtd,custo_unit) values (v_sol,'MERCADO',v_col_rk,v_forn,'Café',1,20) returning id into v_it;
  begin v_res:=public.compras_aprovar(jsonb_build_array(jsonb_build_object('id',v_it,'qtd',1,'custo_unit',20)),'Rk',current_date,array[30]); v_out := v_out || 'CASO 3   geral COM coleção -> APROVOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 3   geral COM coleção -> BARRADO: '||sqlerrm||E'\n'; end;

  insert into public.compras_solicitacoes(criado_por,origem) values ('b429c361-45e3-4c86-b0e5-2b8d6969d506','manual') returning id into v_sol;
  insert into public.compras_itens(solicitacao_id,categoria,colecao_id,fornecedor_id,insumo,qtd,custo_unit) values (v_sol,'TECIDO',null,v_forn,'Malha',1,50) returning id into v_it;
  begin v_res:=public.compras_aprovar(jsonb_build_array(jsonb_build_object('id',v_it,'qtd',1,'custo_unit',50)),'Rk',current_date,array[30]); v_out := v_out || 'CASO 4   produção SEM coleção -> APROVOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 4   produção SEM coleção -> BARRADO: '||sqlerrm||E'\n'; end;

  insert into public.compras_solicitacoes(criado_por,origem) values ('b429c361-45e3-4c86-b0e5-2b8d6969d506','manual') returning id into v_sol;
  insert into public.compras_itens(solicitacao_id,categoria,colecao_id,fornecedor_id,insumo,qtd,custo_unit) values (v_sol,'TECIDO',v_col_rk,v_forn,'Malha2',2,100) returning id into v_it_4b;
  select colecao into v_txt from public.compras_itens where id=v_it_4b;
  v_out := v_out || 'CASO 4c  texto colecao do item (trigger) -> "'||coalesce(v_txt,'NULL')||'"  (esp: Coleção Orla Dezembro 2026)'||E'\n';
  v_res:=public.compras_aprovar(jsonb_build_array(jsonb_build_object('id',v_it_4b,'qtd',2,'custo_unit',100)),'Rk',current_date,array[30]);
  v_ped_prod:=(v_res->>'pedido')::uuid;
  v_out := v_out || 'CASO 4b  produção COM coleção -> APROVOU '||(v_res->>'numero')||' (colecao_id='||coalesce(v_res->>'colecao_id','NULL')||')'||E'\n';
  select rateio_grupos->0->>'colecao' into v_rateio_col from public.compras_pedidos where id=v_ped_prod;
  v_out := v_out || 'CASO 4d  rateio_grupos do pedido -> colecao="'||coalesce(v_rateio_col,'NULL')||'"  (esp: Coleção Orla Dezembro 2026)'||E'\n';

  v_gasto:=public.compras_colecoes_gasto();
  select 'gasto='||(p->>'gasto')||' budget='||(p->>'budget')||' pct='||coalesce(p->>'pct','-') into v_rk from jsonb_array_elements(v_gasto) p where (p->>'colecao_id')=v_col_rk::text;
  v_out := v_out || 'CASO 5   GASTO Orla -> '||coalesce(v_rk,'?')||'  (esp gasto=200 budget=50000 pct=0.4) | painel='||jsonb_array_length(v_gasto)||' coleções (legado fora)'||E'\n';

  -- pedido NÃO-TESTE (9999) para checar compras_cap_listar devolvendo o nome da coleção
  insert into public.compras_pedidos(numero,fornecedor_id,empresa,data_faturamento,prazo_dias,valor_total,categoria_principal,rateio_grupos,status,criado_por,colecao_id)
    values ('9999',v_forn,'Rk',current_date,array[30],200,'TECIDO','[]'::jsonb,'aberto','b429c361-45e3-4c86-b0e5-2b8d6969d506',v_col_rk) returning id into v_ped9999;
  insert into public.compras_solicitacoes(criado_por,origem) values ('b429c361-45e3-4c86-b0e5-2b8d6969d506','manual') returning id into v_sol;
  insert into public.compras_itens(solicitacao_id,categoria,colecao_id,fornecedor_id,insumo,qtd,custo_unit,status,pedido_id) values (v_sol,'TECIDO',v_col_rk,v_forn,'Malha3',2,100,'aprovado',v_ped9999);
  select p->>'colecao' into v_cap_col from jsonb_array_elements(public.compras_cap_listar()) p where p->>'numero'='9999';
  v_out := v_out || 'CASO 2b  cap_listar pedido 9999 -> colecao="'||coalesce(v_cap_col,'NULL')||'"  (esp: Coleção Orla Dezembro 2026)'||E'\n';

  -- trava pós-envio: pedido e item
  update public.compras_pedidos set enviado_cap_em=now() where id=v_ped_prod;
  begin update public.compras_pedidos set colecao_id=v_col_pl where id=v_ped_prod; v_out := v_out || 'CASO 6a  mudar coleção do PEDIDO pós-envio -> PERMITIU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 6a  mudar coleção do PEDIDO pós-envio -> BLOQUEOU: '||sqlerrm||E'\n'; end;
  begin update public.compras_itens set colecao_id=v_col_pl where id=v_it_4b; v_out := v_out || 'CASO 6b  mudar coleção do ITEM pós-envio -> PERMITIU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 6b  mudar coleção do ITEM pós-envio -> BLOQUEOU: '||sqlerrm||E'\n'; end;

  -- 9 itens antigos: texto livre e sem colecao_id, inalterados
  select md5(coalesce(string_agg(coalesce(colecao,'∅'),'|' order by id),'')), count(*) filter (where colecao_id is not null)
    into v_snap1, v_cid1 from public.compras_itens where import_chave like 'plan_%';
  v_out := v_out || 'CASO 9   9 itens antigos: texto_igual='||(v_snap0=v_snap1)||' | com_colecao_id='||v_cid1||' (esp true/0)'||E'\n';

  v_out := v_out || format('CASO 8   intactos: plan_itens=%s (esp 9) | TESTE-1=%s (esp 1) | parcelas=%s (esp 2)',
    (select count(*) from public.compras_itens where import_chave like 'plan_%'),
    (select count(*) from public.compras_pedidos where numero='TESTE-1'),
    (select count(*) from public.compras_pedido_parcelas pc join public.compras_pedidos p on p.id=pc.pedido_id where p.numero='TESTE-1')) || E'\n';

  -- não-admin não enxerga budget nem gasto
  perform set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"compras_papel":"solicitante"}}',true);
  set local role authenticated;
  begin select count(*) into v_bud from public.compras_colecoes_budget; v_out := v_out || 'CASO 7a  budget p/ não-admin -> '||v_bud||' linha(s) (esp 0 pela RLS)'||E'\n';
  exception when others then v_out := v_out || 'CASO 7a  budget p/ não-admin -> SEM ACESSO: '||sqlerrm||E'\n'; end;
  begin perform public.compras_colecoes_gasto(); v_out := v_out || 'CASO 7b  gasto p/ não-admin -> RETORNOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 7b  gasto p/ não-admin -> BLOQUEADO: '||sqlerrm||E'\n'; end;
  reset role;

  raise exception E'RESULTADO 0015 (ROLLBACK — nada gravado):\n%', v_out;
end $$;

rollback;
