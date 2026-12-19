CREATE OR REPLACE FUNCTION public.ds_sonuc()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- tradelab #58: ds_ham → ds_sinyal. Yeni sinyal eklenir; eski satırlar güncellenir, silinmez.
declare n_yeni int; n_gun int; n_fiyat int;
begin
  insert into ds_sinyal (permaticker, gun, ticker, sirket, sektor, grup, seviye, giris, puan, elendi, pespese, atr3, hacim5, toparlama, ust52, endeks, gradual, bilanco_belirsiz, bilanco_10gun)
  select x.permaticker, x.d, t.ticker, t.name, t.sector, x.grp, x.seviye, x.c, x.puan, x.elendi, x.pespese, x.atr3, x.hacim5, coalesce(x.toparlama,false), coalesce(x.ust52,false), x.endeks, x.gradual, x.belirsiz, false
  from ds_hesap x left join sh_tickers2 t on t.permaticker=x.permaticker
  where x.kural and not x.bil and x.bil_veri
  on conflict (permaticker, gun) do nothing;
  get diagnostics n_yeni = row_count;
  update ds_sinyal s set seviye=x.seviye, giris=x.c, puan=x.puan, elendi=x.elendi, pespese=x.pespese, atr3=x.atr3, hacim5=x.hacim5,
     toparlama=coalesce(x.toparlama,false), ust52=coalesce(x.ust52,false), endeks=x.endeks, gradual=x.gradual, bilanco_belirsiz=x.belirsiz,
     bilanco_10gun = s.bilanco_10gun or x.bil, guncellendi=now()
  from ds_hesap x where x.permaticker=s.permaticker and x.d=s.gun;
  get diagnostics n_gun = row_count;
  update ds_sinyal s set
     geri_alma_gun = (select min(k.n) from (select row_number() over (order by p.date) - 1 n, p.closeadj from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun) k where k.closeadj > s.seviye),
     getiri = (select p.closeadj from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun order by p.date desc limit 1) / s.giris - 1,
     son_fiyat_gunu = (select max(p.date) from sh_sep p where p.permaticker=s.permaticker and p.date >= s.gun);
  get diagnostics n_fiyat = row_count;
  return jsonb_build_object('yeni', n_yeni, 'guncel', n_gun, 'fiyat', n_fiyat);
end $function$;
