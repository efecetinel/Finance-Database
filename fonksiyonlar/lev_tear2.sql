CREATE OR REPLACE FUNCTION public.lev_tear2(p_c text)
 RETURNS jsonb
 LANGUAGE sql
AS $function$
with m as (select to_char(date,'YYYY-MM') x, exp(sum(ln(1+r_strat))) gs, exp(sum(ln(1+coalesce(r_und,0)))) gb, avg(inpos::int) pos from lev_t where c=p_c group by 1),
q as (select x, pos, exp(sum(ln(gs)) over (order by x)) eq, exp(sum(ln(gb)) over (order by x)) beq from m),
d as (select *, eq/max(eq) over (order by x)-1 dd, beq/max(beq) over (order by x)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(x order by x), 'eq', jsonb_agg(round(eq::numeric,4) order by x), 'beq', jsonb_agg(round(beq::numeric,4) order by x),
 'dd', jsonb_agg(round(dd::numeric,4) order by x), 'bdd', jsonb_agg(round(bdd::numeric,4) order by x), 'pos', jsonb_agg(round(pos::numeric,2) order by x)) from d $function$;
