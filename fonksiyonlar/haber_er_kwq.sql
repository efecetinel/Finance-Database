CREATE OR REPLACE FUNCTION public.haber_er_kwq(p_kw text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$ with k as (select regexp_replace(p_kw,'!biz$','') kw, p_kw ~ '!biz$' biz)
 select (select string_agg('keyword='||public.haber_er_enc(x),'&') from unnest(string_to_array(split_part(kw,'#',1),'|')) x)
  || case when position('|' in split_part(kw,'#',1))>0 then '&keywordOper=or' else '' end || '&keywordLoc=title'
  || case when position('#' in kw)>0 then '&conceptUri=http%3A%2F%2Fen.wikipedia.org%2Fwiki%2F'||public.haber_er_enc(split_part(kw,'#',2)) else '' end
  || case when biz then '&categoryUri=news%2FBusiness' else '' end from k $function$;
