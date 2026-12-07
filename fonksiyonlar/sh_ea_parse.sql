CREATE OR REPLACE FUNCTION public.sh_ea_parse()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare v_n int;
begin
 insert into sh_ea
 select t.permaticker, a[1], a[2]::date, a[3]
 from sh_raw r, lateral unnest(string_to_array(r.content, E'\n')) with ordinality l(line, i), lateral (select string_to_array(l.line, ',') a) z
 left join sh_tickers2 t on t.ticker=z.a[1]
 where r.k like 'ev_%' and l.i>1 and l.line<>'' and ('|'||z.a[3]||'|') like '%|22|%'
 on conflict do nothing;
 get diagnostics v_n = row_count; return v_n;
end $function$;
