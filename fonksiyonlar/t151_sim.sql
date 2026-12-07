CREATE OR REPLACE FUNCTION public.t151_sim(p_strat text, p_cost double precision)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare d date; cash float8 := 1; eqv float8; c record; sz float8; n int; b record; h float8 := p_cost/2;
begin
 create temp table if not exists pos(tid bigint, symbol_id bigint, exit_date date, val float8, last_px float8) on commit drop;
 truncate pos;
 delete from t150_eq where strat=p_strat and cost=p_cost;
 for d in select date from daily_bars where symbol_id=69834 and date between '2013-07-01' and '2026-11-14' order by date loop
   update pos p set val = p.val * x.adj_close / p.last_px, last_px = x.adj_close
     from daily_bars x where x.symbol_id=p.symbol_id and x.date=d and x.adj_close>0;
   select coalesce(sum(val),0) into eqv from pos where exit_date<=d;
   cash := cash + eqv*(1-h);
   delete from pos where exit_date<=d;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   eqv := eqv + cash;
   for c in select t.id, t.symbol_id, t.exit_date from t151_tr2 t where t.entry_date=d and (p_strat='su' or t.sig)
            order by case when p_strat='sf' then -t.ear else 0 end, md5(t.id::text) loop
     exit when n>=30;
     sz := least(eqv/30, cash);
     exit when sz <= 1e-9;
     select open, close, adj_close into b from daily_bars where symbol_id=c.symbol_id and date=d;
     continue when b.open is null or b.open<=0 or b.close<=0 or b.adj_close<=0;
     insert into pos values (c.id, c.symbol_id, c.exit_date, sz*(1-h)*b.close/b.open, b.adj_close);
     cash := cash - sz; n := n+1;
   end loop;
   select count(*), coalesce(sum(val),0) into n, eqv from pos;
   insert into t150_eq values (p_strat, p_cost, d, cash+eqv, eqv/(cash+eqv), n);
 end loop;
 insert into runner_settings(key,value,updated_at) values('t151_'||p_strat||'_'||p_cost, now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
