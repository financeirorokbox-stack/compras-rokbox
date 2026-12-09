-- Correção de segurança do RLS de compras_itens / compras_solicitacoes.
-- Problema: o WITH CHECK não restringia o status novo nem pedido_id, então o
-- dono conseguia mudar o próprio item de 'pendente' para 'aprovado' e preencher
-- campos que são só do admin. Só o admin aprova.

-- 1) INSERT do dono: status 'pendente' e sem pedido
drop policy if exists item_ins_own on public.compras_itens;
create policy item_ins_own on public.compras_itens for insert to authenticated
  with check (
    public.compras_usuario_ativo()
    and status = 'pendente' and pedido_id is null
    and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid())
  );

-- 2) UPDATE do dono: só mantém 'pendente' ou 'cancelado'; sem pedido
drop policy if exists item_upd_own on public.compras_itens;
create policy item_upd_own on public.compras_itens for update to authenticated
  using (public.compras_usuario_ativo() and status = 'pendente'
         and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()))
  with check (status in ('pendente','cancelado') and pedido_id is null
         and exists (select 1 from public.compras_solicitacoes s where s.id = solicitacao_id and s.criado_por = auth.uid()));

-- 3) Trigger em itens: não-admin não altera status (além de pendente->cancelado) nem campos de aprovação.
--    service_role / postgres / admin passam direto.
create or replace function public.compras_itens_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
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
drop trigger if exists compras_itens_guard_trg on public.compras_itens;
create trigger compras_itens_guard_trg before update on public.compras_itens
  for each row execute function public.compras_itens_guard();

-- 4) Trigger em solicitações: dono não muda criado_por nem origem.
create or replace function public.compras_sol_guard()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if current_user <> 'authenticated' or public.compras_e_admin() then
    return new;
  end if;
  if new.criado_por is distinct from old.criado_por or new.origem is distinct from old.origem then
    raise exception 'Dono não pode alterar criado_por nem origem';
  end if;
  return new;
end $$;
drop trigger if exists compras_sol_guard_trg on public.compras_solicitacoes;
create trigger compras_sol_guard_trg before update on public.compras_solicitacoes
  for each row execute function public.compras_sol_guard();
