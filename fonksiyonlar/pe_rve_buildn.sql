CREATE OR REPLACE FUNCTION public.pe_rve_buildn()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare n int; begin
 insert into pe_setn(sname, permaticker, tier, ea, d0d, qtr, per, t0, dp61, v, drift, dw, g, dec)
 select 'rve', x.permaticker, x.tier, x.ea, x.d0d, x.qtr, x.per, x.t0, x.dp61, x.v, x.drift, x.dw, x.g,
   ntile(10) over (partition by x.tier, x.qtr order by x.v)
 from (
  select r.permaticker, r.tier, r.ea, r.d0d, r.qtr, r.per, r.t0, r.dp61, r.drift, r.dw, e.pp61/nullif(e.pp1,0)-1 g,
    e.v0 / nullif(pv.av,0) v
  from pe_r4n r join pe_ev2n e on e.permaticker=r.permaticker and e.ea=r.ea
  cross join lateral (select avg(q.v0) av, count(*) k from (select p.v0 from pe_ev2n p where p.permaticker=r.permaticker and p.d0d < r.d0d and p.v0 > 0 order by p.d0d desc limit 4) q) pv
  where r.tier in ('micro','small') and r.ear > 0 and e.v0 > 0 and pv.k >= 2 and e.pp1 > 0
 ) x where x.v is not null;
 get diagnostics n=row_count;
 perform pe_set_ct_buildn('rve');
 insert into runner_settings(key,value) values ('pe_rve', n::text||' '||now()) on conflict (key) do update set value=excluded.value;
 return n; end $function$;
