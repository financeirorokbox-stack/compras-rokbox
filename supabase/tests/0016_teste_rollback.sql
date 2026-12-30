-- TESTE COM ROLLBACK da migração 0016 (estilista cria coleções).
-- Rodar no SQL Editor. NÃO grava nada: BEGIN ... ROLLBACK.
-- A saída aparece como a MENSAGEM DE ERRO do RAISE EXCEPTION final (uma linha por caso).

begin;

-- ===================== 0016 (aplicada só nesta transação) =====================
create or replace function public.compras_colecao_salvar(
  p_tipo text, p_nome text default null, p_mes text default null,
  p_cliente text default null, p_pedido text default null,
  p_budget numeric default null, p_ativa boolean default true, p_id uuid default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_exib text; v_id uuid; v_admin uuid;
  v_is_admin boolean; v_is_estilista boolean;
begin
  v_is_admin     := public.compras_e_admin();
  v_is_estilista := coalesce((auth.jwt() -> 'app_metadata' ->> 'compras_papel') = 'compras_estilista', false);
  if p_id is not null then
    if not v_is_admin then raise exception 'Apenas admin edita coleções.' using errcode = '42501'; end if;
  elsif v_is_admin then
    null;
  elsif v_is_estilista then
    if p_budget is not null then raise exception 'Budget só o admin define.'; end if;
  else
    raise exception 'Sem permissão para cadastrar coleções.' using errcode = '42501';
  end if;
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

-- ===================== CASOS DE TESTE (saída no RAISE EXCEPTION final) =====================
do $$
declare
  -- solicitante/produção são barrados ANTES de inserir, então o id fictício não encosta na FK.
  v_sol  constant uuid := '00000000-0000-0000-0000-000000000001';  -- solicitante (teste)
  v_pro  constant uuid := '00000000-0000-0000-0000-000000000002';  -- produção (teste)
  v_adm  constant uuid := 'b429c361-45e3-4c86-b0e5-2b8d6969d506';  -- admin real
  C_SOL  constant text := '{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated","app_metadata":{"compras_papel":"compras_solicitante"}}';
  C_PRO  constant text := '{"sub":"00000000-0000-0000-0000-000000000002","role":"authenticated","app_metadata":{"compras_papel":"compras_producao"}}';
  C_ADM  constant text := '{"sub":"b429c361-45e3-4c86-b0e5-2b8d6969d506","app_metadata":{"compras_papel":"admin"}}';
  -- estilista = usuário REAL (criado_por tem FK para auth.users); papel vem do claim, não do cadastro.
  v_est  uuid; C_EST text;
  r jsonb; v_est_rk uuid; v_adm_id uuid; v_quem uuid; v_bud int; v_val numeric; v_out text := E'\n';
begin
  select id into v_est from auth.users where coalesce(raw_app_meta_data->>'compras_papel','') = 'compras_estilista' order by created_at limit 1;
  if v_est is null then select id into v_est from auth.users where id <> v_adm order by created_at limit 1; end if;
  if v_est is null then v_est := v_adm; end if;
  C_EST := json_build_object('sub', v_est::text, 'role', 'authenticated',
                             'app_metadata', json_build_object('compras_papel', 'compras_estilista'))::text;

  -- ===== ESTILISTA =====
  perform set_config('request.jwt.claims', C_EST, true);

  r := public.compras_colecao_salvar('rokbox','EstTest','Janeiro 2027'); v_est_rk := (r->>'id')::uuid;
  select criado_por into v_quem from public.compras_colecoes where id = v_est_rk;
  v_out := v_out || 'CASO 1  estilista cria Rokbox -> "'||(r->>'nome_exibicao')||'" | criado_por=estilista? '||(v_quem = v_est)||'  (esp: Coleção EstTest Janeiro 2027 / true)'||E'\n';

  r := public.compras_colecao_salvar('pl',null,null,'TesteCli','900');
  v_out := v_out || 'CASO 2  estilista cria PL     -> "'||(r->>'nome_exibicao')||'"  (esp: PL TesteCli pedido 900)'||E'\n';
  r := public.compras_colecao_salvar('wl',null,null,'TesteCli','901');
  v_out := v_out || 'CASO 3  estilista cria WL     -> "'||(r->>'nome_exibicao')||'"  (esp: WL TesteCli pedido 901)'||E'\n';

  begin r := public.compras_colecao_salvar('rokbox','ComBudget','Fevereiro 2027',null,null, 1000);
    v_out := v_out || 'CASO 4  estilista + budget -> CRIOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 4  estilista + budget -> BARRADO: '||sqlerrm||E'\n'; end;

  begin r := public.compras_colecao_salvar('rokbox','EstTest2','Janeiro 2027',null,null,null,true, v_est_rk);
    v_out := v_out || 'CASO 5  estilista EDITA -> EDITOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 5  estilista EDITA -> BARRADO: '||sqlerrm||E'\n'; end;

  begin r := public.compras_colecao_salvar('rokbox','EstTest','Janeiro 2027',null,null,null,false, v_est_rk);
    v_out := v_out || 'CASO 6  estilista DESATIVA -> DESATIVOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 6  estilista DESATIVA -> BARRADO: '||sqlerrm||E'\n'; end;

  -- estilista nunca vê R$ (RLS no budget + gasto admin-only)
  set local role authenticated;
  begin select count(*) into v_bud from public.compras_colecoes_budget;
    v_out := v_out || 'CASO 7  estilista lê budget -> '||v_bud||' linha(s)  (esp 0 pela RLS)'||E'\n';
  exception when others then v_out := v_out || 'CASO 7  estilista lê budget -> SEM ACESSO: '||sqlerrm||E'\n'; end;
  begin perform public.compras_colecoes_gasto();
    v_out := v_out || 'CASO 8  estilista lê gasto -> RETORNOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 8  estilista lê gasto -> BLOQUEADO: '||sqlerrm||E'\n'; end;
  reset role;

  -- ===== ADMIN continua podendo tudo =====
  perform set_config('request.jwt.claims', C_ADM, true);
  r := public.compras_colecao_salvar('rokbox','AdminTest','Marco 2027',null,null, 5000); v_adm_id := (r->>'id')::uuid;
  select valor into v_val from public.compras_colecoes_budget where colecao_id = v_adm_id;
  v_out := v_out || 'CASO 9  admin cria c/ budget -> "'||(r->>'nome_exibicao')||'" budget='||coalesce(v_val::text,'NULL')||'  (esp: Coleção AdminTest Marco 2027 / 5000)'||E'\n';
  r := public.compras_colecao_salvar('rokbox','AdminTest','Abril 2027',null,null,null,true, v_adm_id);
  v_out := v_out || 'CASO 10 admin EDITA -> "'||(r->>'nome_exibicao')||'"  (esp: Coleção AdminTest Abril 2027)'||E'\n';

  -- ===== solicitante / produção NÃO criam =====
  perform set_config('request.jwt.claims', C_SOL, true);
  begin r := public.compras_colecao_salvar('rokbox','SolTest','Maio 2027');
    v_out := v_out || 'CASO 11 solicitante cria -> CRIOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 11 solicitante cria -> BARRADO: '||sqlerrm||E'\n'; end;

  perform set_config('request.jwt.claims', C_PRO, true);
  begin r := public.compras_colecao_salvar('rokbox','ProTest','Junho 2027');
    v_out := v_out || 'CASO 12 produção cria -> CRIOU (ERRADO!)'||E'\n';
  exception when others then v_out := v_out || 'CASO 12 produção cria -> BARRADO: '||sqlerrm||E'\n'; end;

  raise exception E'RESULTADO 0016 (ROLLBACK — nada gravado):\n%', v_out;
end $$;

rollback;
