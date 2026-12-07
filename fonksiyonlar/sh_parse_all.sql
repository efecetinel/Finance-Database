CREATE OR REPLACE FUNCTION public.sh_parse_all()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists sh_actions;
  create table sh_actions as
  select a[1]::date date, a[2] action, a[3] ticker, a[4] name, nullif(nullif(a[5],''),'N/A') value_txt, nullif(a[6],'N/A') contraticker, nullif(a[7],'N/A') contraname
  from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o), lateral (select sh_csv(x) a) z
  where r.k like 'actm\_%' and o>1 and x<>'';
  alter table sh_actions add column value float8;
  update sh_actions set value = case when value_txt ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then value_txt::float8 end where true;
  drop table if exists sh_sp500;
  create table sh_sp500 as
  select a[1]::date date, a[2] action, a[3] ticker, a[4] name, nullif(a[5],'N/A') contraticker, a[7] note
  from sh_raw r, unnest(string_to_array(r.content, E'\n')) with ordinality u(x,o), lateral (select sh_csv(x) a) z
  where (r.k like 'sp500\_%' or r.k like 'sp500h\_%') and o>1 and x<>'';
  insert into runner_settings(key,value,updated_at) values ('sh_parse_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $function$;
