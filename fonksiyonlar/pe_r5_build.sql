CREATE OR REPLACE FUNCTION public.pe_r5_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create table if not exists pe_r5 as
 with x as (select e.*,
   e.pp1/nullif(e.pm2,0)-1 - ((select ci from pe_ci c where c.tier=e.tier and c.date=e.dp1)/(select ci from pe_ci c where c.tier=e.tier and c.date=e.dm2)-1) ear,
   e.pp61/nullif(e.pp1,0)-1 - ((select ci from pe_ci c where c.tier=e.tier and c.date=e.dp61)/(select ci from pe_ci c where c.tier=e.tier and c.date=e.dp1)-1) drift,
   e.pp61/nullif(e.pp1,0)-1 raw60,
   e.o0/nullif(e.c_1,0)-1 gap, e.v0/nullif(e.v20,0) rv20,
   date_trunc('quarter', e.d0d)::date qtr, case when e.d0d < '2016-01-01' then 'ana' else 'kontrol' end per
  from pe_ev3b e where e.pm2 > 0 and e.pp1 > 0),
 q as (select tier, percentile_cont(0.01) within group (order by drift) lo, percentile_cont(0.99) within group (order by drift) hi from x where drift is not null group by tier)
 select x.*, least(greatest(x.drift, q.lo), q.hi) dw,
   ntile(10) over (partition by x.tier, x.qtr order by x.ear) dec
 from x join q using (tier) where x.ear is not null and x.drift is not null;
 insert into runner_settings(key,value) values ('pe_ev3_step', 'r5 '||now()) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
