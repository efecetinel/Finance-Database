CREATE OR REPLACE FUNCTION public.tr_manip_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; st date; n int := 0; cur_sym bigint := null;
begin
  delete from tr_manip_excl where symbol_id is not null;
  for r in select l.symbol_id, l.date,
             sum(coalesce(l.lu,false)::int) over (partition by l.symbol_id order by l.date rows 9 preceding) lu10,
             sum(coalesce(l.lk,false)::int) over (partition by l.symbol_id order by l.date rows 59 preceding) lk60
           from tr_lock l order by l.symbol_id, l.date loop
    if cur_sym is distinct from r.symbol_id then
      if st is not null then insert into tr_manip_excl values (cur_sym, null, st, null); n:=n+1; end if;
      cur_sym := r.symbol_id; st := null;
    end if;
    if st is null then
      if r.lu10 >= 5 and r.date >= '2013-01-01' then st := r.date; end if;
    else
      if r.date >= st + interval '6 months' and r.lk60 = 0 then
        insert into tr_manip_excl values (r.symbol_id, null, st, r.date); n:=n+1; st := null;
      end if;
    end if;
  end loop;
  if st is not null then insert into tr_manip_excl values (cur_sym, null, st, null); n:=n+1; end if;
  update tr_manip_excl e set code=y.code from symbols y where y.id=e.symbol_id;
  return n;
end $function$;
