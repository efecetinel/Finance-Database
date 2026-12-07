CREATE OR REPLACE FUNCTION public.sharp_list(p_only text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Katalog: sert günler. spy = SPY'nin tümü; sp = S&P hisselerinden sabit rastgele 500 (md5 sırası) (2026-11-11)
 with s as (
   select e.* from cat_sharp_ev e join symbols y on y.id=e.symbol_id
   where (p_only='spy') = (y.code='SPY')
   order by case when p_only='sp' then md5(e.symbol_id::text||e.d::text) end, e.d desc
   limit case when p_only='sp' then 500 end)
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',s.symbol_id,'code',y.code,'start',s.d,'dir',s.dir,'z',s.z) order by s.d desc),'[]'::jsonb)
 from s join symbols y on y.id=s.symbol_id $function$;
