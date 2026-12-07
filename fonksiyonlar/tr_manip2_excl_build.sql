CREATE OR REPLACE FUNCTION public.tr_manip2_excl_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare t record; e date; last_end date; cur_sym bigint := -1;
begin
 create temp table m on commit drop as
 select symbol_id, date, mult_h, (mult_h>=10) f,
   (l > lag(h) over w or h < lag(l) over w) g,
   row_number() over w rn,
   sum((mult_h>=10)::int) over (w rows between 60 preceding and 1 preceding) c60
 from tr_mh window w as (partition by symbol_id order by date);
 create temp table runs on commit drop as
 select *, rn - row_number() over (partition by symbol_id order by date) grp from m where f;
 create temp table trig on commit drop as
 select symbol_id, min(date) d, max(mult) mx, max(gs) gs from (
   select symbol_id, grp, date, max(mult_h) over w mult,
     count(*) over w k, avg(coalesce(g,false)::int) over w gs
   from runs window w as (partition by symbol_id, grp order by date)) z
 where k>=10 and gs>=0.2 group by symbol_id, grp;
 for t in select * from trig order by symbol_id, d loop
   if t.symbol_id <> cur_sym then cur_sym := t.symbol_id; last_end := null; end if;
   if last_end is not null and t.d <= last_end then continue; end if;
   select min(date) into e from m where m.symbol_id=t.symbol_id and m.date >= (t.d + interval '6 months')::date and coalesce(m.c60,0)=0;
   insert into tr_manip_excl2 values (t.symbol_id, (select code from symbols where id=t.symbol_id), t.d, e, t.mx, t.gs);
   last_end := coalesce(e, '9999-01-01');
 end loop;
 insert into runner_settings(key,value,updated_at) values('tr_manip2_excl_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
