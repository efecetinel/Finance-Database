CREATE OR REPLACE FUNCTION public.bt_av_gece(p_max integer DEFAULT 300)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- Kuyruk: 1 takvim isteği + yakın zamanda bilançosu olup sonucu henüz yazılmamış hisseler (sonuç isteği).
declare v_n int;
begin
  insert into public.bilanco_takvim_av_istek(tur) values('takvim');
  insert into public.bilanco_takvim_av_istek(tur,kod,permaticker,sym)
  select 'sonuc', q.kod, q.permaticker, split_part(q.kod,'.US',1) from (
    select distinct on (b.kod) b.kod, b.permaticker, b.report_date from public.bilanco_takvim b
    where b.kod like '%.US' and b.actual is null and b.report_date between current_date - 30 and current_date
      and exists (select 1 from public.bt_kod() k where k.kod=b.kod and k.son is null)
    order by b.kod, b.report_date desc) q
  order by q.report_date desc limit p_max;
  get diagnostics v_n = row_count;
  return v_n + 1;
end $function$;
