CREATE OR REPLACE FUNCTION public.pead_c_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 create table pead_c as
 with c0 as (
  select c.id, c.tier, c.d0, e.symbol_id, c.ear, (c.eps_actual-c.eps_estimate)/nullif(c.p_1,0) sue,
    case when c.eps_actual is null or c.eps_estimate is null then null when c.eps_actual>c.eps_estimate then 'beat' when c.eps_actual<c.eps_estimate then 'miss' else 'esit' end bm,
    c.car, case when u.cikis is null then array_length(c.car,1) else (select count(*) from unnest(x.ds) d where d>c.d0 and d<=u.cikis)::int - 1 end kcut,
    x.raw[(select min(i) from generate_subscripts(x.ds,1) i where x.ds[i]>=x.base)-1] pc
  from pead_car c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id join pead_px2 x on x.id=c.id)
 select c0.id, c0.tier, c0.d0, c0.symbol_id, c0.ear, c0.sue, c0.bm, c0.car[1:c0.kcut] car,
   b.open/nullif(c0.pc,0)-1 gap
 from c0 left join daily_bars b on b.symbol_id=c0.symbol_id and b.date=c0.d0
 where c0.kcut>=1;
 alter table pead_c add column q_sue int, add column q_ear int, add column q_gap int;
 update pead_c p set q_sue=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by sue) q from pead_c where sue is not null and abs(sue)<1) z where z.id=p.id;
 update pead_c p set q_ear=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by ear) q from pead_c where ear is not null) z where z.id=p.id;
 update pead_c p set q_gap=z.q from (select id, ntile(5) over (partition by tier, date_trunc('quarter',d0) order by gap) q from pead_c where gap is not null and gap between -0.9 and 5) z where z.id=p.id;
 create table pead_w as
 select tier, k, percentile_cont(0.01) within group (order by v) lo, percentile_cont(0.99) within group (order by v) hi
 from (select tier, k, v from pead_c, unnest(car) with ordinality t(v,k) where k in (4,19,59) ) z group by 1,2;
 insert into runner_settings(key,value,updated_at) values('pead_c_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
