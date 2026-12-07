CREATE OR REPLACE FUNCTION public.sn_yukle(p_liste text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  insert into stocknews_istek(eid, permaticker, ticker, d0d, adaylar)
  select split_part(r,',',1)::bigint, split_part(r,',',2)::bigint, split_part(r,',',3), to_date(split_part(r,',',4),'YYMMDD'),
         sn_adaylar(split_part(r,',',3), split_part(r,',',2)::bigint, to_date(split_part(r,',',4),'YYMMDD'))
  from unnest(string_to_array(p_liste, ';')) r where r <> ''
  on conflict (eid) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
