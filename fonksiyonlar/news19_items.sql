CREATE OR REPLACE FUNCTION public.news19_items(p_id bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_HABER19: seçili olayın haber başlıkları (en fazla 8). [başlık, kaynak, link, tarih]
select coalesce(jsonb_agg(jsonb_build_array(x->>'title', x->>'source_name', x->>'news_url', x->>'date')), '[]'::jsonb)
from (select x from news_events e, jsonb_array_elements(e.items) with ordinality a(x,i) where e.id=p_id order by i limit 8) s
$function$;
