-- Fase M — parte 1/2 (SCHEMA): "Compras Fora do Budget" (categorias tipo 'geral').
-- NÃO migra dados. Só adiciona a coluna `tipo`, estende o grupo para 'GERAL'
-- e cadastra as 8 categorias 'geral' aprovadas (todas já existentes no CAP do Gestão).
-- Idempotente. Segue em MODO TESTE.

-- 1) coluna tipo: 'producao' (as 26 atuais, via default) ou 'geral' (fora do budget/rateio)
alter table public.compras_categorias
  add column if not exists tipo text not null default 'producao';

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'compras_categorias_tipo_check'
  ) then
    alter table public.compras_categorias
      add constraint compras_categorias_tipo_check check (tipo in ('producao','geral'));
  end if;
end $$;

-- 2) estende o check de `grupo` para aceitar 'GERAL' (mantendo os existentes)
alter table public.compras_categorias drop constraint if exists compras_categorias_grupo_check;
alter table public.compras_categorias
  add constraint compras_categorias_grupo_check
  check (grupo in ('CMV','PRODUTO ACABADO','CMV PL','CMV WL','GERAL'));

-- 3) as 8 categorias 'geral' aprovadas (grupo GERAL). Idempotente por nome (UNIQUE).
insert into public.compras_categorias (nome, grupo, tipo, ativa, ordem) values
  ('MATERIAL DE ESCRITÓRIO', 'GERAL', 'geral', true, 100),
  ('EQUIPAMENTOS',           'GERAL', 'geral', true, 101),
  ('EQUIPAMENTOS DE INF.',   'GERAL', 'geral', true, 102),
  ('MERCADO',                'GERAL', 'geral', true, 103),
  ('GRÁFICA',                'GERAL', 'geral', true, 104),
  ('SEGURANÇA DO TRABALHO',  'GERAL', 'geral', true, 105),
  ('LIMPEZA/ FAXINA',        'GERAL', 'geral', true, 106),
  ('REFORMA',                'GERAL', 'geral', true, 107)
on conflict (nome) do update
  set grupo = excluded.grupo,
      tipo  = excluded.tipo,
      ativa = true;

-- GASOLINA, EVENTO e CONFRATERNIZAÇÃO NÃO entram no Compras (seguem direto no CAP do Gestão).
