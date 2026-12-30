-- 0016: a ESTILISTA (compras_estilista) passa a CRIAR coleções novas.
-- Só objetos compras_. Segue em MODO TESTE.
-- Regras:
--   - compras_estilista pode CRIAR coleção nova (p_id nulo), SEM budget.
--       -> se mandar p_budget, recusa: "Budget só o admin define."
--   - Editar (p_id preenchido), desativar e definir budget: continuam SÓ admin.
--   - compras_colecoes_budget e compras_colecoes_gasto seguem só admin (estilista nunca vê R$).
--   - criado_por grava quem criou (admin ou estilista).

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

  -- Autorização por ação:
  if p_id is not null then
    -- edição de coleção existente (inclui ativar/desativar via este RPC): só admin
    if not v_is_admin then raise exception 'Apenas admin edita coleções.' using errcode = '42501'; end if;
  elsif v_is_admin then
    null;                                   -- admin cria livremente (com ou sem budget)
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

  -- Budget: só chega aqui com p_budget não nulo se for admin (estilista já foi barrado acima).
  if p_budget is not null then
    insert into public.compras_colecoes_budget (colecao_id, valor, atualizado_por)
      values (v_id, p_budget, v_admin)
      on conflict (colecao_id) do update set valor = excluded.valor, atualizado_em = now(), atualizado_por = excluded.atualizado_por;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'nome_exibicao', v_exib);
end $$;

-- grants (idênticos à 0015; reafirmados)
revoke all on function public.compras_colecao_salvar(text,text,text,text,text,numeric,boolean,uuid) from public, anon;
grant execute on function public.compras_colecao_salvar(text,text,text,text,text,numeric,boolean,uuid) to authenticated;
