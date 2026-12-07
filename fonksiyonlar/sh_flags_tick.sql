CREATE OR REPLACE FUNCTION public.sh_flags_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_y int; v_n int;
begin
  if not exists (select 1 from pg_indexes where indexname='sh_sep_date_i') then
    create index sh_sep_date_i on sh_sep(date);
    return 0;
  end if;
  select y into v_y from sh_flags_q where not done order by y limit 1;
  if v_y is null then perform cron.unschedule('sh-flags'); return 0; end if;
  v_n := sh_flags_build(v_y);
  update sh_flags_q set done=true, n=v_n where y=v_y;
  return v_n;
end $function$;
