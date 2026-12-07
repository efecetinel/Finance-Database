CREATE OR REPLACE FUNCTION public.kazanc_bulten_yukle(p text, p_asama integer DEFAULT 1)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into kazanc_bulten_istek(permaticker, cik, d0d, et, accession, asama, adim, durum)
  select split_part(x,',',1)::bigint, split_part(x,',',2)::bigint, split_part(x,',',3)::date,
         replace(split_part(x,',',4),'T',' ')::timestamp, nullif(split_part(x,',',5),''), p_asama,
         case when nullif(split_part(x,',',5),'') is null then 'acc_ara' else 'index' end, 'bekliyor'
  from unnest(string_to_array(p, ';')) x where x <> ''
  on conflict (permaticker, d0d) do update set cik = excluded.cik, et = excluded.et, accession = coalesce(kazanc_bulten_istek.accession, excluded.accession);
  get diagnostics n = row_count;
  return n;
end $function$;
