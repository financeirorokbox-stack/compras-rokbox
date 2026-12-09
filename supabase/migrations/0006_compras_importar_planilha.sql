-- C1: importação da planilha. Só LÊ sistema_dados; nunca grava nela.
-- Identidade = id do item (import_chave). Solicitação criada preguiçosamente (sem delete).
-- Aviso "qtd nova" é ACRESCENTADO (concat), sem repetir texto igual.

alter table public.compras_itens add column if not exists aviso text;

create or replace function public.compras_norm(t text) returns text language sql immutable as $$
  select upper(trim(translate(coalesce(t,''),
    'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ',
    'aaaaaeeeeiiiiooooouuuucAAAAAEEEEIIIIOOOOOUUUUC')));
$$;
create or replace function public.compras_norm_col(t text) returns text language sql immutable as $$
  select trim(regexp_replace(
           regexp_replace(regexp_replace(public.compras_norm(t),'^(PL|WL)[[:space:]\-]+',''),
             '[[:space:]\-]+[0-9]+[[:space:]]*$',''),
           '[[:space:]]+',' ','g'));
$$;

create or replace function public.compras_importar_planilha()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_depara jsonb; v_colpl jsonb; v_compras jsonb; v_admin uuid; v_sol uuid := null; rec jsonb;
  v_chave text; v_insumo text; v_cor text; v_qtd numeric; v_un text; v_custo numeric;
  v_forn_txt text; v_forn_ofi text; v_forn_id uuid; v_secao text; v_cat text;
  v_cliente text; v_col text; v_aviso text; v_msg text;
  v_total int:=0; v_ins int:=0; v_avi int:=0; v_mud int:=0;
begin
  if not public.compras_e_admin() then raise exception 'Apenas admin pode importar a planilha.'; end if;
  select (valor::jsonb)              into v_depara  from public.sistema_dados where chave='deParaFornecedores';
  select (valor::jsonb)              into v_colpl   from public.sistema_dados where chave='colecoesPL';
  select ((valor::jsonb)->'compras') into v_compras from public.sistema_dados where chave='planilhasCustoCompras';
  if v_compras is null then return jsonb_build_object('ok',true,'inseridos',0,'msg','sem planilha'); end if;
  v_admin := coalesce(auth.uid(), (select id from auth.users where (raw_app_meta_data->>'role')='admin' order by created_at limit 1));

  for rec in select value from jsonb_array_elements(v_compras)
  loop
    v_qtd := coalesce(nullif(rec->>'qtdComprar','')::numeric,0);
    if v_qtd <= 0 then continue; end if;
    v_chave := rec->>'id'; if v_chave is null then continue; end if;
    v_total := v_total + 1;

    v_insumo := nullif(trim(rec->>'insumo'),'');
    v_cor    := nullif(trim(rec->>'cor'),'');
    v_un     := nullif(trim(rec->>'unidade'),'');
    v_custo  := case
      when nullif(rec->>'custoUnitCompra','') is not null then (rec->>'custoUnitCompra')::numeric
      when nullif(rec->>'custoComprar','')    is not null then round((rec->>'custoComprar')::numeric / v_qtd, 4)
      else coalesce(nullif(rec->>'custoUnitConsumo','')::numeric,0) end;

    v_forn_txt := nullif(trim(rec->>'fornecedor'),'');
    v_forn_ofi := v_depara ->> public.compras_norm(v_forn_txt);
    v_forn_id  := null;
    if v_forn_ofi is not null then select id into v_forn_id from public.compras_fornecedores where nome=v_forn_ofi; end if;

    v_secao := public.compras_norm(rec->>'secao');
    v_cat := case
      when v_secao in ('TECIDOS','TECIDO')       then 'TECIDO PL'
      when v_secao in ('AVIAMENTOS','AVIAMENTO') then 'AVIAMENTOS PL'
      when v_secao in ('EMBALAGENS','EMBALAGEM') then 'SACOLAS/ EMBALAGENS/ CABIDES'
      else null end;
    if v_cat is not null and not exists (select 1 from public.compras_categorias where nome=v_cat) then v_cat := null; end if;

    v_cliente := nullif(trim(rec->>'cliente'),''); v_col := null;
    if v_cliente is not null and v_colpl is not null then
      select e->>'nome' into v_col from jsonb_array_elements(v_colpl) e
      where public.compras_norm_col(e->>'nome')=public.compras_norm_col(v_cliente)
         or public.compras_norm_col(e->>'cliente')=public.compras_norm_col(v_cliente)
         or exists (select 1 from jsonb_array_elements_text(coalesce(e->'apelidos','[]'::jsonb)) a
                    where public.compras_norm_col(a)=public.compras_norm_col(v_cliente))
      limit 1;
      if v_col is not null and not exists (select 1 from public.compras_colecoes where nome=v_col) then v_col := null; end if;
    end if;

    if exists (select 1 from public.compras_itens where import_chave=v_chave) then
      v_msg := 'planilha mudou: qtd nova '||v_qtd;
      update public.compras_itens
        set aviso = case
          when aviso is null or aviso = '' then v_msg
          when position(v_msg in aviso) > 0 then aviso
          else aviso || ' | ' || v_msg end
        where import_chave=v_chave and status='pendente' and qtd is distinct from v_qtd;
      if found then v_mud := v_mud + 1; end if;
    else
      if v_sol is null then
        insert into public.compras_solicitacoes (criado_por, origem, obs)
          values (v_admin,'planilha','Importação '||to_char(now(),'YYYY-MM-DD HH24:MI'))
          returning id into v_sol;
      end if;
      v_aviso := null;
      if v_forn_id is null then v_aviso := concat_ws(' | ', v_aviso, 'fornecedor a vincular ('||coalesce(v_forn_txt,'?')||')'); end if;
      if v_cat is null    then v_aviso := concat_ws(' | ', v_aviso, 'categoria a definir'); end if;
      if v_col is null    then v_aviso := concat_ws(' | ', v_aviso, 'coleção a definir'); end if;
      insert into public.compras_itens
        (solicitacao_id, empresa, categoria, colecao, fornecedor_id, fornecedor_texto, insumo, cor, qtd, unidade, custo_unit, status, import_chave, aviso)
      values
        (v_sol, null, v_cat, v_col, v_forn_id, v_forn_txt, v_insumo, v_cor, v_qtd, v_un, v_custo, 'pendente', v_chave,
         case when v_aviso is not null then 'Importação: '||v_aviso else null end);
      v_ins := v_ins + 1; if v_aviso is not null then v_avi := v_avi + 1; end if;
    end if;
  end loop;

  return jsonb_build_object('ok',true,'total',v_total,'inseridos',v_ins,'com_aviso',v_avi,'qtd_mudou',v_mud,'solicitacao',v_sol);
end $$;

revoke all on function public.compras_importar_planilha() from public, anon;
grant execute on function public.compras_importar_planilha() to authenticated;

-- ATENÇÃO pg_cron: NÃO ligar agora. Quando a planilha voltar a sincronizar, criar uma
-- função interna SEM checagem de admin, só para o cron, e revogar execute de todos:
--   create or replace function public.compras_importar_planilha_job() returns jsonb ... (corpo sem o "if not compras_e_admin")
--   revoke all on function public.compras_importar_planilha_job() from public, anon, authenticated;
--   create extension if not exists pg_cron;
--   select cron.schedule('compras_import_hora','0 * * * *', $$ select public.compras_importar_planilha_job(); $$);
