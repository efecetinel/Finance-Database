CREATE OR REPLACE FUNCTION public.tr_atr_rma_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare s record; ds date[]; hs float8[]; ls float8[]; cs float8[]; i int; tr float8; a float8; n int;
begin
 for s in select distinct symbol_id from tr_atrx loop
  select array_agg(date order by date), array_agg(high*adj_close/close order by date), array_agg(low*adj_close/close order by date), array_agg(adj_close order by date)
   into ds, hs, ls, cs from daily_bars where symbol_id=s.symbol_id and date>='2021-01-01' and close>0 and adj_close>0;
  n := coalesce(array_length(ds,1),0); a := null;
  for i in 2..n loop
   tr := greatest(hs[i], cs[i-1]) - least(ls[i], cs[i-1]);
   if i <= 15 then a := coalesce(a,0) + tr/14.0; if i < 15 then continue; end if;
   else a := (a*13 + tr)/14.0; end if;
   if ds[i] >= '2021-11-18' then insert into tr_atr_rma values (s.symbol_id, ds[i], a) on conflict do nothing; end if;
  end loop;
 end loop;
 insert into runner_settings(key,value,updated_at) values('tr_atr_rma_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
