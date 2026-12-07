CREATE OR REPLACE FUNCTION public.ga_finish()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; n int; lim int; h int; kd text; x int;
begin
 update ga_ev g set relgap = g.gap_atr / nullif(z.med,0), nprev = z.np
 from (select g1.id, (select percentile_cont(.5) within group (order by abs(p.gap_atr)) from (select gap_atr from ga_ev p where p.symbol_id=g1.symbol_id and p.d0<g1.d0 and p.d0>=g1.d0-500 and p.gap_atr is not null order by p.d0 desc limit 4) p) med,
              (select count(*) from (select 1 from ga_ev p where p.symbol_id=g1.symbol_id and p.d0<g1.d0 and p.d0>=g1.d0-500 and p.gap_atr is not null limit 4) q) np
       from ga_ev g1 where g1.tier='micro') z where z.id=g.id;
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, g.relgap, u.cikis, b.ds
  from rv_ev c join ga_ev g on g.id=c.id join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier='micro' and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null and g.nprev>=2 and g.relgap is not null
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['g2','g1','gx'] loop
   if kd='g2' and not (r.gap>0 and r.relgap>=2) then continue; end if;
   if kd='g1' and not (r.gap>0 and r.relgap<2) then continue; end if;
   if kd='gx' and not (r.gap>0 and r.relgap>=2 and r.rvol>=2) then continue; end if;
   foreach h in array array[20,60] loop
    if kd='gx' and h=20 then continue; end if;
    x := least(3+h, lim);
    insert into orb_tr values ('micro', r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
 perform orb_sim('micro','L','g2',60,0.01);
 perform orb_sim('micro','L','g1',60,0.01);
 perform orb_sim('micro','L','g2',20,0.01);
 perform orb_sim('micro','L','g1',20,0.01);
 perform orb_sim('micro','L','gx',60,0.01);
 insert into runner_settings(key,value,updated_at) values('ga_finish_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
