CREATE OR REPLACE FUNCTION public.bt_av_collect(p_ceyrek integer DEFAULT 2)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- Dönem eşleme: aynı kodda ±20 gün içinde satır varsa o satır güncellenir (EODHD/AV dönem sonu farkı çift satır üretmesin).
-- Takvim: yalnız sonucu yazılmamış (actual boş) satırlar güncellenir. Sonuç: son p_ceyrek çeyrek yazılır.
declare r record; j jsonb; v_n int; v_tak int := 0; v_son int := 0; v_tek int := 0;
begin
  for r in select i.*, h.status_code st, h.content c, h.error_msg em from public.bilanco_takvim_av_istek i
           join net._http_response h on h.id=i.req and h.created >= i.at - interval '2 minutes' where i.durum='gonderildi' loop
    begin
      if r.st is distinct from 200 then raise exception 'HTTP %', r.st; end if;
      if r.tur='takvim' then
        if r.c not like 'symbol,name,reportDate%' then raise exception '%', left(r.c,120); end if;
        with c as (select split_part(l,',',1) sym, nullif(split_part(l,',',-5),'')::date rd, nullif(split_part(l,',',-4),'')::date fde,
                          nullif(split_part(l,',',-3),'')::numeric est, nullif(split_part(l,',',-2),'') cur, nullif(replace(split_part(l,',',-1),E'\r',''),'') tod
                   from regexp_split_to_table(r.c, E'\n') l where l !~ '^symbol,' and length(l) > 5),
        m as (select distinct on (k.kod, c.fde) k.kod, k.permaticker, c.* from c join public.bt_kod() k on k.kod = replace(c.sym,'.','-')||'.US' and k.son is null
              where c.rd is not null and c.fde is not null order by k.kod, c.fde, c.rd),
        t as (select m.*, coalesce((select b.donem from public.bilanco_takvim b where b.kod=m.kod and abs(b.donem-m.fde)<=45 order by abs(b.donem-m.fde) limit 1), m.fde) donem from m),
        up as (insert into public.bilanco_takvim as b(kod,donem,permaticker,report_date,before_after_market,currency,estimate,kaynak)
               select distinct on (kod,donem) kod,donem,permaticker,rd,public.bt_av_bam(tod),cur,est,'AV' from t order by kod,donem,rd
               on conflict (kod,donem) do update set report_date=excluded.report_date,
                  before_after_market=coalesce(excluded.before_after_market,b.before_after_market), estimate=coalesce(excluded.estimate,b.estimate),
                  kaynak='AV', guncellendi=now()
               where b.actual is null and (b.report_date, coalesce(b.estimate,-99999), coalesce(b.before_after_market,'')) is distinct from
                     (excluded.report_date, coalesce(excluded.estimate,b.estimate,-99999), coalesce(excluded.before_after_market,b.before_after_market,''))
               returning 1)
        select count(*) into v_n from up;
        v_tak := v_tak + v_n;
      else
        j := r.c::jsonb;
        if j ? 'Information' or j ? 'Note' then
          update public.bilanco_takvim_av_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(coalesce(j->>'Information',j->>'Note'),120) where id=r.id;
          v_tek := v_tek+1; continue;
        end if;
        if jsonb_typeof(j->'quarterlyEarnings') is distinct from 'array' then raise exception 'çeyrek verisi yok: %', left(r.c,100); end if;
        with q as (select (e->>'fiscalDateEnding')::date fde, nullif(e->>'reportedDate','None')::date rd,
                          case when e->>'reportedEPS' ~ '^-?[0-9.]+$' then (e->>'reportedEPS')::numeric end act,
                          case when e->>'estimatedEPS' ~ '^-?[0-9.]+$' then (e->>'estimatedEPS')::numeric end est,
                          case when e->>'surprise' ~ '^-?[0-9.]+$' then (e->>'surprise')::numeric end dif,
                          case when e->>'surprisePercentage' ~ '^-?[0-9.]+$' then (e->>'surprisePercentage')::numeric end pct,
                          e->>'reportTime' tod
                   from jsonb_array_elements(j->'quarterlyEarnings') with ordinality t(e,o) where o <= p_ceyrek),
        t as (select q.*, coalesce((select b.donem from public.bilanco_takvim b where b.kod=r.kod and abs(b.donem-q.fde)<=45 order by abs(b.donem-q.fde) limit 1), q.fde) donem from q where q.rd is not null and q.act is not null),
        up as (insert into public.bilanco_takvim as b(kod,donem,permaticker,report_date,before_after_market,currency,actual,estimate,difference,percent,kaynak)
               select distinct on (donem) r.kod,donem,r.permaticker,rd,public.bt_av_bam(tod),'USD',act,est,dif,pct,'AV' from t order by donem, rd desc
               on conflict (kod,donem) do update set report_date=excluded.report_date, before_after_market=coalesce(excluded.before_after_market,b.before_after_market),
                  actual=excluded.actual, estimate=coalesce(excluded.estimate,b.estimate), difference=excluded.difference, percent=excluded.percent, kaynak='AV', guncellendi=now()
               where (b.report_date,b.actual,coalesce(b.estimate,-99999)) is distinct from (excluded.report_date,excluded.actual,coalesce(excluded.estimate,b.estimate,-99999))
               returning 1)
        select count(*) into v_n from up;
        v_son := v_son + v_n;
      end if;
      update public.bilanco_takvim_av_istek set durum='tamam', satir=v_n, hata=null where id=r.id;
    exception when others then
      update public.bilanco_takvim_av_istek set durum=case when r.deneme>=4 then 'hata' else 'bekliyor' end, hata=left(coalesce(r.em,sqlerrm),200) where id=r.id;
      v_tek := v_tek+1;
    end;
  end loop;
  return jsonb_build_object('takvim_satir',v_tak,'sonuc_satir',v_son,'tekrar',v_tek,'kalan',(select count(*) from public.bilanco_takvim_av_istek where durum in ('bekliyor','gonderildi')));
end $function$;
