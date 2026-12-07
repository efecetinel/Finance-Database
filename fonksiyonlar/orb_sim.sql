CREATE OR REPLACE FUNCTION public.orb_sim(p_tier text, p_dir text, p_kind text, p_hold integer, p_cost double precision)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; hc float8 := p_cost/2; key text := p_tier||'_'||p_dir||'_'||p_kind||'_'||p_hold||'_'||p_cost; sg int := case when p_dir='L' then 1 else -1 end;
begin
 drop table if exists opos; create temp table opos(tid bigint, symbol_id bigint, exit_date date, exit_open boolean, psz float8, pin float8, px float8) on commit drop;
 truncate opos;
 delete from orb_eq where k=key;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   -- açılışta çıkanlar
   update opos p set px = x.open*x.adj_close/x.close from daily_bars x where p.exit_open and p.exit_date=d and x.symbol_id=p.symbol_id and x.date=d and x.close>0;
   select coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into eqv from opos where exit_open and exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where exit_open and exit_date<=d;
   -- girişler (açılış)
   select count(*), coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into n, eqv from opos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date, t.exit_open from orb_tr t where t.tier=p_tier and t.dir=p_dir and t.kind=p_kind and t.hold=p_hold and t.entry_date=d order by md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash); exit when sz<=1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0;
     insert into opos values (c.id, c.symbol_id, c.exit_date, c.exit_open, sz*(1-hc), b.open*b.adj_close/b.close, b.open*b.adj_close/b.close);
     cash := cash - sz; n := n+1;
   end loop;
   -- kapanış fiyatı
   update opos p set px = x.adj_close from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into eqv from opos where not exit_open and exit_date<=d;
   cash := cash + eqv*(1-hc); delete from opos where not exit_open and exit_date<=d;
   select count(*), coalesce(sum(greatest(0, psz*(1 + sg*(px/pin-1)))),0) into n, eqv from opos;
   insert into orb_eq values (key, d, cash+eqv, eqv/nullif(cash+eqv,0), n);
 end loop;
end $function$;
