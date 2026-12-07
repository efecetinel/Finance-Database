CREATE OR REPLACE FUNCTION public.ga_tick2()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare yy int;
begin
 select y into yy from ga_q2 where not done order by y limit 1;
 if yy is null then perform cron.unschedule('ga_tick2'); perform ga_finish_s(); return; end if;
 insert into ga_ev(id,tier,symbol_id,d0,gap_atr,atr20)
 select r.id, r.tier, r.symbol_id, r.d0, (x.o0 - x.cprev)/nullif(x.atr,0), x.atr
 from rv_ev r
 cross join lateral (
   select max(o) filter (where rn=1) o0, max(cp) filter (where rn=1) cprev,
          avg(greatest(h,cp)-least(l,cp)) filter (where rn>1 and cp is not null) atr,
          count(*) filter (where rn>1 and cp is not null) nb
   from (select o,h,l, lead(c) over (order by date desc) cp, row_number() over (order by date desc) rn
         from (select date, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c
               from daily_bars where symbol_id=r.symbol_id and date<=r.d0 and close>0 and adj_close>0 order by date desc limit 22) b) b2) x
 where extract(year from r.d0)=yy and r.tier='small' and x.nb>=15
 on conflict do nothing;
 update ga_q2 set done=true where y=yy;
end $function$;
