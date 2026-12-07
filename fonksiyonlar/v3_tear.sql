CREATE OR REPLACE FUNCTION public.v3_tear(p_side text)
 RETURNS jsonb
 LANGUAGE sql
AS $function$
with q as (select rm, exp(sum(ln(1+strat)) over (order by rm)) eq, exp(sum(ln(1+bench)) over (order by rm)) beq, on_strat from v3_m where side=p_side),
d as (select *, eq/max(eq) over (order by rm)-1 dd, beq/max(beq) over (order by rm)-1 bdd from q)
select jsonb_build_object('x', jsonb_agg(to_char(rm,'YYYY-MM') order by rm), 'eq', jsonb_agg(round(eq::numeric,4) order by rm), 'beq', jsonb_agg(round(beq::numeric,4) order by rm),
 'dd', jsonb_agg(round(dd::numeric,4) order by rm), 'bdd', jsonb_agg(round(bdd::numeric,4) order by rm), 'pos', jsonb_agg(case when on_strat then 0.5 else 0 end order by rm)) from d $function$;
