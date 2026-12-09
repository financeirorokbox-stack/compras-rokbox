-- Dinheiro em centavos: custo_total arredondado a 2 casas.
alter table public.compras_itens drop column custo_total;
alter table public.compras_itens add column custo_total numeric
  generated always as (round(coalesce(qtd,0)*coalesce(custo_unit,0)+coalesce(frete,0)-coalesce(desconto,0), 2)) stored;
