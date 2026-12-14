CREATE OR REPLACE FUNCTION public.ct_yukle(p text)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  with x as (select split_part(r,',',1)::bigint eid, split_part(r,',',2)::bigint pt, split_part(r,',',3) t, to_date(split_part(r,',',4),'YYMMDD') d
             from unnest(string_to_array(p,';')) r where btrim(r)<>''),
  i as (insert into public.call_transcript_istek (eid, permaticker, ticker, d0d, adaylar, ceyrek_adaylari)
        select eid, pt, t, d, public.sn_adaylar(t, pt, d), public.ct_ceyrekler(d) from x
        on conflict (eid) do update set permaticker=excluded.permaticker, ticker=excluded.ticker, d0d=excluded.d0d, adaylar=excluded.adaylar, ceyrek_adaylari=excluded.ceyrek_adaylari
          where public.call_transcript_istek.durum not in ('bulundu') returning 1)
  select count(*) into v_n from i;
  return v_n;
end $function$;
