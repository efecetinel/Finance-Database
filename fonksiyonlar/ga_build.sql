CREATE OR REPLACE FUNCTION public.ga_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 insert into ga_ev
 select r.id, r.tier, r.symbol_id, r.d0, (x.o0 - x.cprev)/nullif(x.atr,0), x.atr
 from rv_ev r
 cross join lateral (
   with b as (select date, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c
              from daily_bars where symbol_id=r.symbol_id and date<=r.d0 and close>0 and adj_close>0 order by date desc limit 22),
   b2 as (select *, lead(c) over (order by date desc) cp from b)
   select (select o from b2 where date=r.d0) o0,
          (select cp from b2 where date=r.d0) cprev,
          (select avg(greatest(h,cp)-least(l,cp)) from b2 where date<r.d0 and cp is not null) atr,
          (select count(*) from b2 where date<r.d0 and cp is not null) nb) x
 where r.symbol_id in (select symbol_id from rv_ev where tier='micro') and x.nb>=15
 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values('ga_build_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
