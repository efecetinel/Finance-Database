CREATE OR REPLACE FUNCTION public.tr_kap_mali_parse(p_di bigint, s text)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare v_sunum text; v_nit text; v_cur text; v_carp numeric; n int;
begin
  v_sunum := btrim(substring(s from 'Sunum Para Birimi\\u003c/td\\u003e.*?\\u003ctd\\u003e([^\\]*)\\u003c/td'));
  v_nit := btrim(substring(s from 'Finansal Tablo Niteliği\\u003c/td\\u003e.*?\\u003ctd\\u003e([^\\]*)\\u003c/td'));
  v_cur := btrim(regexp_replace(coalesce(v_sunum,''), '^[0-9.]+\s*', ''));
  v_carp := case when v_sunum ~ '^[0-9.]+\s' then replace(substring(v_sunum from '^([0-9.]+)'),'.','')::numeric else 1 end;
  with k(kalem, element, tur) as (values
    ('hasilat','ifrs-full_Revenue','d'), ('esas_faaliyet_kari','ifrs-full_ProfitLossFromOperatingActivities','d'),
    ('ana_ortaklik_payi','ifrs-full_ProfitLossAttributableToOwnersOfParent','d'), ('donem_kari','ifrs-full_ProfitLoss','d'),
    ('donen_varliklar','ifrs-full_CurrentAssets','i'), ('nakit','ifrs-full_CashAndCashEquivalents','i'),
    ('maddi_duran_varliklar','ifrs-full_PropertyPlantAndEquipment','i'), ('toplam_varliklar','ifrs-full_Assets','i'),
    ('kisa_vadeli_yukumlulukler','ifrs-full_CurrentLiabilities','i'), ('uzun_vadeli_yukumlulukler','ifrs-full_NoncurrentLiabilities','i'),
    ('toplam_ozkaynaklar','ifrs-full_Equity','i'), ('ana_ortakliga_ait_ozkaynaklar','ifrs-full_EquityAttributableToOwnersOfParent','i')),
  t0 as (select ord tno, x, substring(x from '^([a-z_0-9]+)') rol from regexp_split_to_table(s, 'financial-table tbl_') with ordinality z(x, ord) where ord>1),
  t as (select distinct on (rol) * from t0 order by rol, tno),
  h as (select t.tno, (3 + hh.o)::int colid, btrim(hh.m[1]) baslik, btrim(hh.m[2]) tarih from t,
        regexp_matches(t.x, 'class=\\"context-header\\"(?: column-id=\\"\d+\\")?\\u003e\\u003cdiv\\u003e\\u003cdiv class=\\"gwt-HTML multi-language-content content-tr\\" style=\\"display: block;\\"\\u003e([^\\]*)\\u003cbr/\\u003e([^\\]*)\\u003c/div', 'g') with ordinality hh(m, o)),
  tt as (select tno, case when bool_and(tarih ~ '^\d{2}\.\d{2}\.\d{4}$') then 'i' when bool_and(tarih ~ '^\d{2}\.\d{2}\.\d{4}\s*-\s*\d{2}\.\d{2}\.\d{4}$') then 'd' end tur, count(*) nh from h group by tno),
  r as (select t.tno, t.rol, rr.ord rord, substring(rr.x from 'taxonomy-field-name\\"\\u003e([^|\\]*)\|') el, rr.x
        from t join tt using (tno), regexp_split_to_table(t.x, 'taxonomy-field-name-cell') with ordinality rr(x, ord) where rr.ord>1 and tt.nh <= 6),
  v as (select r.tno, r.rol, r.rord, r.el, m[1]::int kolon, m[2] val from r join k on k.element=r.el,
        regexp_matches(r.x, 'col-order-class-(\d+)\\"\\u003e\\u003cdiv\\u003e\\u003cdiv class=\\"[^\\]*\\" title=\\"([^\\]*)\\"', 'g') m),
  vv as (select k.kalem, v.*, h.baslik, h.tarih from v join k on k.element=v.el join tt on tt.tno=v.tno and tt.tur=k.tur
         join h on h.tno=v.tno and h.colid=v.kolon where v.val ~ '^-?[0-9]+(\.[0-9]+)?$'),
  ilk as (select distinct on (kalem) kalem, tno from vv order by kalem, tno),
  sec as (select distinct on (vv.kalem, vv.kolon) vv.* from vv join ilk using (kalem, tno) order by vv.kalem, vv.kolon, vv.rord)
  insert into tr_kap_mali(disclosure_index, code, stock_codes, yil, donem, kalem, element, rol, kolon, kolon_baslik, bas_tarih, bit_tarih, ham_deger, deger_tl, para_birimi, yuvarlama, sunum_ham, konsolide, okundu)
  select p_di, btrim(split_part(f.stock_codes, ',', 1)), f.stock_codes, f.yil, f.donem, sec.kalem, sec.el, sec.rol, sec.kolon, sec.baslik,
    case when sec.tarih ~ '-' then to_date(btrim(split_part(sec.tarih,'-',1)),'DD.MM.YYYY') end,
    to_date(btrim(case when sec.tarih ~ '-' then split_part(sec.tarih,'-',2) else sec.tarih end),'DD.MM.YYYY'),
    sec.val::numeric, case when v_cur in ('TL','TRY') then round(sec.val::numeric * v_carp) end, v_cur, v_carp, v_sunum,
    case when v_nit ilike 'Konsolide Olmayan%' then false when v_nit ilike 'Konsolide%' then true end, now()
  from sec join tr_kap_finansal_rapor f on f.disclosure_index=p_di
  on conflict (disclosure_index, kalem, kolon) do update set ham_deger=excluded.ham_deger, deger_tl=excluded.deger_tl, kolon_baslik=excluded.kolon_baslik,
    bas_tarih=excluded.bas_tarih, bit_tarih=excluded.bit_tarih, para_birimi=excluded.para_birimi, yuvarlama=excluded.yuvarlama, sunum_ham=excluded.sunum_ham, konsolide=excluded.konsolide, okundu=now();
  get diagnostics n = row_count;
  return n;
end $function$;
