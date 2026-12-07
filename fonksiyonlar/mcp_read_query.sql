CREATE OR REPLACE FUNCTION public.mcp_read_query(p_sql text, p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
-- MCP: salt okunur sorgu. mcp_reader rolüyle çalışır (yalnız tablo okuma; fonksiyon çalıştırma, yazma yok).
declare r jsonb; q text := btrim(p_sql); me text := current_user;
begin
  q := regexp_replace(q, ';\s*$', '');
  if q ~ ';' then raise exception 'Tek sorgu gönderin (noktalı virgül yok).'; end if;
  if q !~* '^\s*(select|with)\s' then raise exception 'Yalnız SELECT / WITH sorguları.'; end if;
  perform set_config('statement_timeout', '20000', true);
  perform set_config('role', 'mcp_reader', true);
  execute format('select coalesce(jsonb_agg(t), ''[]''::jsonb) from (select * from (%s) s limit %s) t', q, least(greatest(p_limit,1),2000)) into r;
  perform set_config('role', me, true);
  return r;
end $function$;
