CREATE OR REPLACE FUNCTION public.sh_fund_parse(p_k text)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare v_n int;
begin
 insert into sh_fund
 select t.permaticker, a[1], a[3]::date, a[4]::date, nullif(a[5],'')::date, nullif(a[6],'')::date,
  nullif(a[7],'')::numeric, nullif(a[8],'')::numeric, nullif(a[9],'')::numeric, nullif(a[10],'')::numeric, nullif(a[11],'')::numeric,
  nullif(a[12],'')::numeric, nullif(a[13],'')::numeric, nullif(a[14],'')::numeric, nullif(a[15],'')::numeric, nullif(a[16],'')::numeric, nullif(a[17],'')::numeric, nullif(a[18],'')::numeric
 from sh_raw r, lateral unnest(string_to_array(r.content, E'\n')) with ordinality l(line, i), lateral sh_csv(l.line) a
 left join sh_tickers2 t on t.ticker=a[1]
 where r.k=p_k and l.i>1 and l.line<>''
 on conflict do nothing;
 get diagnostics v_n = row_count; return v_n;
end $function$;
