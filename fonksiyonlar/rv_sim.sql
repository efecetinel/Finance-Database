CREATE OR REPLACE FUNCTION public.rv_sim(p_mult double precision, p_cost double precision)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; hc float8 := p_cost/2; key text := 'micro_L_s'||p_mult||'_60_'||p_cost;
begin
 drop table if exists opos; create temp table opos(tid bigint, symbol_id bigint, exit_date date, psz float8, pin float8, px float8) on commit drop;
 delete from orb_eq where k=key;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   select count(*), coalesce(sum(greatest(0, psz*(px/pin))),0) into n, eqv from opos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date, case when r.nprev>=2 and r.rvol>=2 then p_mult else 1 end w
            from orb_tr t left join rv_ev r on r.id=t.id where t.tier='micro' and t.dir='L' and t.kind='t0' and t.hold=60 and t.entry_date=d order by md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv*c.w/30, cash); exit when sz<=1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0;
     insert into opos values (c.id, c.symbol_id, c.exit_date, sz*(1-hc), b.open*b.adj_close/b.close, b.open*b.adj_close/b.close);
     cash := cash - sz; n := n+1;
   end loop;
   update opos p set px = x.adj_close from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(greatest(0, psz*(px/pin))),0) into eqv from opos where exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where exit_date<=d;
   select count(*), coalesce(sum(greatest(0, psz*(px/pin))),0) into n, eqv from opos;
   insert into orb_eq values (key, d, cash+eqv, eqv/nullif(cash+eqv,0), n);
 end loop;
end $function$;
