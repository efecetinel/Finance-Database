CREATE OR REPLACE FUNCTION public.ct_adlar(p_pt bigint)
 RETURNS text[]
 LANGUAGE sql
 STABLE
AS $function$ with n as (
   select name ad from public.sh_tickers2 where permaticker=p_pt
   union select a.contraname from public.sh_actions a where a.action in ('namechangefrom','namechangeto') and a.ticker in (select ticker from public.sh_tickers2 where permaticker=p_pt))
 select array_agg(distinct w) from (select lower(regexp_replace(split_part(btrim(ad),' ',1),'[^A-Za-z0-9&-]','','g')) w from n where ad is not null) z
 where length(w)>=2 and w not in ('the','first','american','united','national','international','global','general','new') $function$;
