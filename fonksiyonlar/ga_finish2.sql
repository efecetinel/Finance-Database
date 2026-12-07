CREATE OR REPLACE FUNCTION public.ga_finish2()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; n int; lim int; h int; kd text; x int;
begin
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, g.relgap, g.gap_atr, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='micro' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.nprev>=2 and g.relgap is not null and g.gap_atr>=1
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['h2','h1','hx'] loop
   if kd='h2' and not (r.relgap>=2) then continue; end if;
   if kd='h1' and not (r.relgap<2) then continue; end if;
   if kd='hx' and not (r.relgap>=2 and r.rvol>=2) then continue; end if;
   foreach h in array array[20,60] loop
    if kd='hx' and h=20 then continue; end if;
    x := least(3+h, lim);
    insert into orb_tr values ('micro', r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
 perform orb_sim('micro','L','h2',60,0.01);
 perform orb_sim('micro','L','h1',60,0.01);
 perform orb_sim('micro','L','h2',20,0.01);
 perform orb_sim('micro','L','h1',20,0.01);
 perform orb_sim('micro','L','hx',60,0.01);
 insert into runner_settings(key,value,updated_at) values('ga_finish2_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
