CREATE OR REPLACE FUNCTION public.rv_build(p_tier text)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; n int; lim int; h int; kd text; x int;
begin
 delete from orb_tr where tier=p_tier and kind in ('r2','r1','ru');
 for r in
  select c.id, c.d0, c.symbol_id, c.gap, c.rvol, u.cikis, b.ds
  from rv_ev c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds from (select date from daily_bars x where x.symbol_id=c.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 70) z) b
  where c.tier=p_tier and c.d0>='2013-07-01' and c.nprev>=2 and c.rvol is not null
    and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 4 or r.ds[1] <> r.d0 then continue; end if;
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis),0); end if;
  if lim < 4 then continue; end if;
  foreach kd in array array['ru','r2','r1'] loop
   if kd='r2' and not (r.gap>0 and r.rvol>=2) then continue; end if;
   if kd='r1' and not (r.gap>0 and r.rvol<2) then continue; end if;
   foreach h in array array[20,60] loop
    x := least(3+h, lim);
    insert into orb_tr values (p_tier, r.id, r.symbol_id, 'L', kd, h, r.ds[3], r.ds[x], false);
   end loop;
  end loop;
 end loop;
end $function$;
