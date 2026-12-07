CREATE OR REPLACE FUNCTION public.gap_events()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_GAP: 2019 gap günleri ve sebepleri (test 101/102). [symbol_id, code, gap günü, gap %, hacim katı, tür, sebep, kaynak, kırılım günü, 1 ay getiri %, 1 ay sektöre göre fark %, 3 ay fark %, haber başlığı]
select coalesce(jsonb_agg(jsonb_build_array(r.symbol_id, r.code, r.ed, r.gap, r.vm, r.tur, r.sebep, r.kaynak, r.bd,
 round(100*m21.ret::numeric,1), round(100*(m21.ret-m21.sret)::numeric,1), round(100*(m63.ret-m63.sret)::numeric,1), r.baslik) order by r.ed, r.code), '[]'::jsonb)
from gap_reason r
left join m101 m21 on m21.symbol_id=r.symbol_id and m21.ed=r.ed and m21.k=21
left join m101 m63 on m63.symbol_id=r.symbol_id and m63.ed=r.ed and m63.k=63
$function$;
