CREATE OR REPLACE FUNCTION public.orb_build(p_tier text)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record; n int; rh float8; rl float8; k int; e int; j int; x int; xo boolean; d text; kd text; h int; lim int;
begin
 delete from orb_tr where tier=p_tier;
 for r in
  select c.id, c.d0, e.symbol_id, u.cikis, b.ds, b.o, b.h, b.l, b.c
  from pead_c c join pead_ev e on e.id=c.id join universe_ms2 u on u.year=e.year and u.symbol_id=e.symbol_id
  cross join lateral (select array_agg(date order by date) ds, array_agg(open*adj_close/close order by date) o, array_agg(high*adj_close/close order by date) h,
     array_agg(low*adj_close/close order by date) l, array_agg(adj_close order by date) c
     from (select * from daily_bars x where x.symbol_id=e.symbol_id and x.date>=c.d0 and x.date<=c.d0+150 and x.close>0 and x.adj_close>0 order by date limit 80) z) b
  where c.tier=p_tier and c.d0>='2013-07-01' and not exists (select 1 from ms_exclude_y m where m.year=e.year and m.symbol_id=e.symbol_id)
 loop
  n := coalesce(array_length(r.ds,1),0);
  if n < 5 or r.ds[1] <> r.d0 then continue; end if;
  -- evrenden çıkış sınırı
  lim := n; if r.cikis is not null then lim := coalesce((select max(i) from generate_subscripts(r.ds,1) i where r.ds[i]<=r.cikis), 0); end if;
  if lim < 5 then continue; end if;
  rh := greatest(r.h[1],r.h[2],r.h[3]); rl := least(r.l[1],r.l[2],r.l[3]);
  foreach d in array array['L','S'] loop
   foreach kd in array array['f','u'] loop
    e := null;
    if kd='u' then e := 4;
    else
     for k in 4..least(13, lim-1) loop
      if (d='L' and r.c[k] > rh) or (d='S' and r.c[k] < rl) then e := k+1; exit; end if;
     end loop;
    end if;
    if e is null or e > lim then continue; end if;
    foreach h in array array[20,60] loop
     x := least(e+h, lim); xo := false;
     for j in e..least(e+h-1, lim-1) loop
      if (d='L' and r.c[j] < rl) or (d='S' and r.c[j] > rh) then x := j+1; xo := true; exit; end if;
     end loop;
     insert into orb_tr values (p_tier, r.id, r.symbol_id, d, kd, h, r.ds[e], r.ds[x], xo);
    end loop;
   end loop;
  end loop;
 end loop;
 insert into runner_settings(key,value,updated_at) values('orb_build_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
