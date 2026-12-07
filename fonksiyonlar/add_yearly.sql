CREATE OR REPLACE FUNCTION public.add_yearly(p_test bigint, keys text[], labels text[])
 RETURNS void
 LANGUAGE plpgsql
AS $function$
declare rows jsonb; tbl jsonb;
begin
 select jsonb_agg(r order by yr) into rows from (
  select yr, jsonb_build_array(case when yr=2013 then '2013 (Tem–Ara)' when yr=2026 then '2026 (Kas ortasına kadar)' else yr::text end) ||
   (select jsonb_agg(coalesce((select case when t.ret<0 then '−%'||replace(to_char(abs(t.ret)*100,'FM9990.0'),'.',',') else '%'||replace(to_char(t.ret*100,'FM9990.0'),'.',',') end from yr_tab(keys) t where t.k=kk and t.yr=y.yr),'—') order by ord) from unnest(keys) with ordinality u(kk,ord)) r
  from (select distinct yr from yr_tab(keys)) y) z;
 tbl := jsonb_build_object('title','Yıl yıl getiri','cols', jsonb_build_array('Yıl') || to_jsonb(labels), 'rows', rows);
 update tests set result_table = jsonb_set(coalesce(result_table,'{"tables":[]}'::jsonb), '{tables}',
   (select coalesce(jsonb_agg(x),'[]'::jsonb) from jsonb_array_elements(coalesce(result_table->'tables','[]'::jsonb)) x where x->>'title' <> 'Yıl yıl getiri') || jsonb_build_array(tbl))
 where id=p_test;
end $function$;
