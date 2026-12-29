-- 0015: Coleções + Budget (produção marca coleção; gasto × budget por coleção).
-- Só objetos compras_. Segue em MODO TESTE. Nada apaga (desativar = ativa false).
-- Budget em tabela separada: não-admin nunca vê R$.

-- ============ (A) compras_colecoes: tipo, mes, cliente, pedido, nome_exibicao, criado_por ============
alter table public.compras_colecoes
  add column if not exists tipo          text,
  add column if not exists mes           text,
  add column if not exists cliente       text,
  add column if not exists pedido        text,
  add column if not exists nome_exibicao text,
  add column if not exists criado_por    uuid references auth.users(id);

-- nome deixa de ser obrigatório (PL/WL usam cliente + pedido, não nome)
alter table public.compras_colecoes alter column nome drop not null;

-- registros antigos (as 104 já existentes): viram tipo 'legado' e nome_exibicao = nome.
-- NÃO renomeia nem apaga nenhuma; ativa/inativa fica igual. 'legado' é isento das regras novas.
alter table public.compras_colecoes alter column tipo set default 'legado';
update public.compras_colecoes
  set nome_exibicao = coalesce(nome_exibicao, nome),
      tipo          = coalesce(tipo, 'legado')
  where nome_exibicao is null or tipo is null;
alter table public.compras_colecoes alter column nome_exibicao set not null;
alter table public.compras_colecoes alter column tipo          set not null;

alter table public.compras_colecoes drop constraint if exists compras_colecoes_tipo_check;
alter table public.compras_colecoes add constraint compras_colecoes_tipo_check
  check (tipo in ('rokbox','pl','wl','legado'));

-- item 1: campos obrigatórios por tipo valem só para coleções NOVAS; 'legado' fica isento.
alter table public.compras_colecoes drop constraint if exists compras_colecoes_campos_check;
alter table public.compras_colecoes add constraint compras_colecoes_campos_check check (
  tipo = 'legado'
  or (tipo = 'rokbox' and nullif(btrim(mes),'') is not null)
  or (tipo in ('pl','wl') and nullif(btrim(cliente),'') is not null and nullif(btrim(pedido),'') is not null)
);

-- nome único, sem diferenciar maiúscula/minúscula
create unique index if not exists compras_colecoes_nome_exib_uidx
  on public.compras_colecoes (lower(nome_exibicao));

-- ============ (B) budget em tabela separada (só admin lê/grava) ============
create table if not exists public.compras_colecoes_budget (
  colecao_id     uuid primary key references public.compras_colecoes(id) on delete cascade,
  valor          numeric not null default 0 check (valor >= 0),
  atualizado_em  timestamptz not null default now(),
  atualizado_por uuid references auth.users(id)
);
alter table public.compras_colecoes_budget enable row level security;
drop policy if exists colbud_sel on public.compras_colecoes_budget;
drop policy if exists colbud_ins on public.compras_colecoes_budget;
drop policy if exists colbud_upd on public.compras_colecoes_budget;
create policy colbud_sel on public.compras_colecoes_budget for select to authenticated using (public.compras_e_admin());
create policy colbud_ins on public.compras_colecoes_budget for insert to authenticated with check (public.compras_e_admin());
create policy colbud_upd on public.compras_colecoes_budget for update to authenticated using (public.compras_e_admin()) with check (public.compras_e_admin());
grant select, insert, update on public.compras_colecoes_budget to authenticated;
grant select, insert, update on public.compras_colecoes_budget to service_role;
revoke all on public.compras_colecoes_budget from anon;
revoke truncate, trigger, references, delete on public.compras_colecoes_budget from authenticated;

-- ============ (C) colecao_id na solicitação (item) e no pedido ============
alter table public.compras_itens
  add column if not exists colecao_id uuid references public.compras_colecoes(id);
alter table public.compras_pedidos
  add column if not exists colecao_id uuid references public.compras_colecoes(id);
create index if not exists compras_itens_colecao_idx   on public.compras_itens(colecao_id);
create index if not exists compras_pedidos_colecao_idx on public.compras_pedidos(colecao_id);

-- (C.1) texto colecao do item = nome_exibicao quando há colecao_id (fonte do rateio e do envio ao CP).
-- Itens antigos (colecao_id nulo) mantêm o texto livre que já têm.
create or replace function public.compras_item_colecao_txt()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.colecao_id is not null then
    select nome_exibicao into new.colecao from public.compras_colecoes where id = new.colecao_id;
  end if;
  return new;
end $$;
drop trigger if exists compras_item_colecao_txt_trg on public.compras_itens;
create trigger compras_item_colecao_txt_trg
  before insert or update of colecao_id, colecao on public.compras_itens
  for each row execute function public.compras_item_colecao_txt();

-- ============ (D) gerador do nome único (item 1) ============
create or replace function public.compras_colecao_nome(p_tipo text, p_nome text, p_mes text, p_cliente text, p_pedido text)
returns text language sql immutable as $$
  select case p_tipo
    when 'rokbox' then btrim('Coleção ' || coalesce(nullif(btrim(p_nome),'') || ' ', '') || btrim(coalesce(p_mes,'')))
    when 'pl'     then 'PL ' || btrim(coalesce(p_cliente,'')) || ' pedido ' || btrim(coalesce(p_pedido,''))
    when 'wl'     then 'WL ' || btrim(coalesce(p_cliente,'')) || ' pedido ' || btrim(coalesce(p_pedido,''))
  end;
$$;

-- ============ (E) cadastrar/editar coleção (+ budget) — só admin ============
create or replace function public.compras_colecao_salvar(
  p_tipo text, p_nome text default null, p_mes text default null,
  p_cliente text default null, p_pedido text default null,
  p_budget numeric default null, p_ativa boolean default true, p_id uuid default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare v_exib text; v_id uuid; v_admin uuid;
begin
  if not public.compras_e_admin() then raise exception 'Apenas admin cadastra coleções.' using errcode = '42501'; end if;
  if p_tipo not in ('rokbox','pl','wl') then raise exception 'Tipo inválido (rokbox, pl ou wl).'; end if;
  if p_tipo = 'rokbox' and nullif(btrim(p_mes),'') is null then raise exception 'Coleção Rokbox exige o mês.'; end if;
  if p_tipo in ('pl','wl') and (nullif(btrim(p_cliente),'') is null or nullif(btrim(p_pedido),'') is null) then
    raise exception 'Coleção % exige cliente e número do pedido.', upper(p_tipo); end if;
  if p_budget is not null and p_budget < 0 then raise exception 'Budget não pode ser negativo.'; end if;

  v_exib := public.compras_colecao_nome(p_tipo, p_nome, p_mes, p_cliente, p_pedido);
  if nullif(btrim(v_exib),'') is null then raise exception 'Nome da coleção vazio.'; end if;
  if exists (select 1 from public.compras_colecoes where lower(nome_exibicao) = lower(v_exib) and (p_id is null or id <> p_id)) then
    raise exception 'Já existe uma coleção com esse nome: %', v_exib; end if;

  v_admin := auth.uid();
  if p_id is null then
    insert into public.compras_colecoes (nome, tipo, mes, cliente, pedido, nome_exibicao, ativa, criado_por)
      values (nullif(btrim(p_nome),''), p_tipo, nullif(btrim(p_mes),''), nullif(btrim(p_cliente),''),
              nullif(btrim(p_pedido),''), v_exib, coalesce(p_ativa,true), v_admin)
      returning id into v_id;
  else
    update public.compras_colecoes set
      nome = nullif(btrim(p_nome),''), tipo = p_tipo, mes = nullif(btrim(p_mes),''),
      cliente = nullif(btrim(p_cliente),''), pedido = nullif(btrim(p_pedido),''),
      nome_exibicao = v_exib, ativa = coalesce(p_ativa,true)
      where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Coleção não encontrada.'; end if;
  end if;

  if p_budget is not null then
    insert into public.compras_colecoes_budget (colecao_id, valor, atualizado_por)
      values (v_id, p_budget, v_admin)
      on conflict (colecao_id) do update set valor = excluded.valor, atualizado_em = now(), atualizado_por = excluded.atualizado_por;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'nome_exibicao', v_exib);
end $$;

-- ============ (F) gasto × budget por coleção — só admin ============
create or replace function public.compras_colecoes_gasto()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  if not public.compras_e_admin() then raise exception 'Acesso restrito ao administrador do Compras.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'colecao_id', c.id, 'nome', c.nome_exibicao, 'tipo', c.tipo, 'ativa', c.ativa,
    'budget', coalesce(b.valor,0), 'gasto', coalesce(g.gasto,0),
    'pct', case when coalesce(b.valor,0) > 0 then round(coalesce(g.gasto,0) * 100 / b.valor, 1) else null end
  ) order by c.nome_exibicao), '[]'::jsonb) into v
  from public.compras_colecoes c
  left join public.compras_colecoes_budget b on b.colecao_id = c.id
  left join lateral (
    select sum(p.valor_total) as gasto from public.compras_pedidos p
    where p.colecao_id = c.id and p.status <> 'cancelado'
  ) g on true
  where c.tipo in ('rokbox','pl','wl');   -- novo modelo (legado fica fora do painel de budget)
  return v;
end $$;

-- ============ (G) trava pós-envio do pedido passa a cobrir colecao_id ============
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
           new.cancelado_em, new.motivo_cancelamento, new.enviado_cap_em, new.colecao_id)
       is distinct from
       row(old.numero, old.fornecedor_id, old.empresa, old.data_faturamento, old.prazo_dias,
           old.valor_total, old.categoria_principal, old.rateio_grupos, old.obs, old.status,
           old.cancelado_em, old.motivo_cancelamento, old.enviado_cap_em, old.colecao_id) then
      raise exception 'Pedido já enviado ao Contas a Pagar — cancelar/alterar pelo Gestão.';
    end if;
  end if;
  return new;
end $$;

-- ============ (G.2) trava pós-envio do ITEM cobre colecao_id e colecao (reafirma a 0012) ============
-- O guard da 0012 já bloqueia QUALQUER alteração de item cujo pedido esteja enviado ao CAP
-- (comparação da linha inteira). Recriado aqui idêntico só para documentar que colecao_id/colecao
-- também ficam travados após o envio. Comportamento inalterado.
create or replace function public.compras_itens_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_sent timestamptz;
begin
  if new.pedido_id is not null or old.pedido_id is not null then
    select enviado_cap_em into v_sent from public.compras_pedidos
      where id = coalesce(new.pedido_id, old.pedido_id);
    if v_sent is not null then
      if old.status = 'aprovado' and new.status = 'enviado_cap'
         and (to_jsonb(new) - 'status' - 'custo_total') is not distinct from (to_jsonb(old) - 'status' - 'custo_total') then
        return new; -- transição aprovado->enviado_cap (compras_cap_marcar) permitida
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
-- (trigger compras_itens_guard_trg já existe; só a função é substituída)

-- ============ (H) compras_aprovar: coleção obrigatória p/ produção, vazia p/ geral, 1 coleção por pedido ============
create or replace function public.compras_aprovar(p_itens jsonb, p_empresa text, p_data_fat date, p_prazo_dias integer[], p_numero text DEFAULT NULL::text, p_obs text DEFAULT NULL::text)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare
  v_ids uuid[]; v_forn uuid; v_nforn int; v_falta text; v_total numeric; v_grupos jsonb; v_catprinc text;
  v_ped uuid; v_num text; v_n int; v_i int; v_acc numeric:=0; v_val numeric; v_venc date; v_admin uuid;
  v_ng int; v_rout jsonb; v_racc numeric; v_rval numeric; v_idx int; e jsonb; g jsonb; q numeric; cu numeric; fr numeric; de numeric;
  v_tipo text; v_colecao uuid; v_ncol int;
begin
  if not public.compras_e_admin() then raise exception 'Só admin aprova.'; end if;
  if public.compras_modo_teste() and nullif(trim(p_numero),'') is not null then
    raise exception 'Em MODO TESTE o número do pedido é automático (TESTE-N). Não informe número.'; end if;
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

  -- No-mix: não misturar produção e geral no mesmo pedido
  if (select count(distinct coalesce(cat.tipo,'producao'))
        from public.compras_itens ci left join public.compras_categorias cat on cat.nome = ci.categoria
        where ci.id = any(v_ids)) > 1 then
    raise exception 'Não misture compras de produção e compras gerais no mesmo pedido.'; end if;

  select coalesce(max(cat.tipo),'producao') into v_tipo
    from public.compras_itens ci left join public.compras_categorias cat on cat.nome = ci.categoria
    where ci.id = any(v_ids);

  -- Geral não usa coleção
  if v_tipo = 'geral' and exists (select 1 from public.compras_itens where id = any(v_ids) and colecao_id is not null) then
    raise exception 'Compras gerais não usam coleção.'; end if;

  -- Categoria sempre obrigatória; coleção (colecao_id) obrigatória só para produção
  select string_agg(coalesce(ci.insumo,'(item)'),', ') into v_falta
    from public.compras_itens ci left join public.compras_categorias cat on cat.nome = ci.categoria
    where ci.id = any(v_ids)
      and (ci.categoria is null or (ci.colecao_id is null and coalesce(cat.tipo,'producao') = 'producao'));
  if v_falta is not null then raise exception 'Faltam categoria/coleção em: %', v_falta; end if;

  -- Produção: uma única coleção por pedido
  if v_tipo = 'producao' then
    select count(distinct colecao_id) into v_ncol from public.compras_itens where id = any(v_ids);
    if v_ncol > 1 then raise exception 'Selecione itens de uma única coleção.'; end if;
    select colecao_id into v_colecao from public.compras_itens where id = any(v_ids) limit 1;
  else
    v_colecao := null;
  end if;

  v_admin := coalesce(auth.uid(), (select id from auth.users where (raw_app_meta_data->>'role')='admin' order by created_at limit 1));

  select jsonb_agg(jsonb_build_object('empresa',p_empresa,'categoria',categoria,'colecao',colecao,'valor',v) order by v desc), round(sum(v),2)
    into v_grupos, v_total
  from (select categoria, colecao, round(sum(custo_total),2) v from public.compras_itens where id=any(v_ids) group by categoria, colecao) z;
  if v_total is null or v_total <= 0 then raise exception 'Pedido com total zero.'; end if;
  select categoria into v_catprinc from (
    select (grp->>'categoria') categoria, sum((grp->>'valor')::numeric) tot
    from jsonb_array_elements(v_grupos) grp group by 1 order by 2 desc limit 1) z;

  if public.compras_modo_teste() then
    v_num := 'TESTE-'||nextval('public.compras_pedido_seq_teste')::text;
  else
    v_num := nullif(trim(p_numero),'');
    if v_num is null then raise exception 'Informe o número do pedido.'; end if;
  end if;
  if exists (select 1 from public.compras_pedidos where numero = v_num) then
    raise exception 'Número de pedido já existe: %', v_num; end if;

  insert into public.compras_pedidos (numero, fornecedor_id, empresa, data_faturamento, prazo_dias, valor_total, categoria_principal, rateio_grupos, obs, criado_por, colecao_id)
    values (v_num, v_forn, p_empresa, p_data_fat, p_prazo_dias, v_total, v_catprinc, v_grupos, p_obs, v_admin, v_colecao)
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

  return jsonb_build_object('ok',true,'pedido',v_ped,'numero',v_num,'valor_total',v_total,'parcelas',v_n,'categoria_principal',v_catprinc,'colecao_id',v_colecao);
end $function$;

-- ============ (I) compras_cap_listar: devolve o nome da coleção; incompleto respeita colecao_id ============
create or replace function public.compras_cap_listar()
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare v_result jsonb;
begin
  if not public.compras_e_admin() then
    raise exception 'Acesso restrito ao administrador do Compras.' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(p_obj order by p_obj->>'numero'), '[]'::jsonb) into v_result
  from (
    select jsonb_build_object(
      '_compraPedidoId', ped.id, 'numero', ped.numero, 'empresa', ped.empresa,
      'fornecedor', jsonb_build_object('id', f.id, 'nome', f.nome),
      'valor_total', ped.valor_total, 'categoria_principal', ped.categoria_principal,
      'tipo', it.tipo,
      'colecao', coalesce(
        (select c.nome_exibicao from public.compras_colecoes c where c.id = ped.colecao_id),
        nullif(array_to_string(it.colecoes, ', '), '')),
      'colecao_id', ped.colecao_id,
      'rateio_grupos', ped.rateio_grupos, 'data_faturamento', ped.data_faturamento,
      'obs', ped.obs, 'qtd_itens', it.qtd_itens, 'colecoes', to_jsonb(it.colecoes),
      'parcelas', pcs.parcelas, 'nf', null
    ) as p_obj
    from public.compras_pedidos ped
    join public.compras_fornecedores f on f.id = ped.fornecedor_id
    cross join lateral (
      select count(*)::int as qtd_itens,
        coalesce(array_agg(distinct i.colecao) filter (where i.colecao is not null and i.colecao <> ''), '{}') as colecoes,
        bool_or(i.categoria is null or i.categoria = ''
                or ((i.colecao is null or i.colecao = '') and i.colecao_id is null and coalesce(cat.tipo,'producao') = 'producao')) as tem_incompleto,
        max(coalesce(cat.tipo,'producao')) as tipo
      from public.compras_itens i
      left join public.compras_categorias cat on cat.nome = i.categoria
      where i.pedido_id = ped.id and i.status <> 'cancelado'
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
end $function$;

-- ============ (J) grants das novas RPCs ============
revoke all on function public.compras_colecao_salvar(text,text,text,text,text,numeric,boolean,uuid) from public, anon;
revoke all on function public.compras_colecoes_gasto()                                               from public, anon;
grant execute on function public.compras_colecao_salvar(text,text,text,text,text,numeric,boolean,uuid) to authenticated;
grant execute on function public.compras_colecoes_gasto()                                               to authenticated;
