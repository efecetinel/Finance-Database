CREATE OR REPLACE FUNCTION public.ipo_hafta_baslat()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  insert into public.ipo_istek (ay, kaynak, durum)
  select 'nq_'||to_char(d,'YYYY-MM'), 'nasdaq', 'bekliyor' from unnest(array[date_trunc('month', current_date), date_trunc('month', current_date) - interval '1 month']) d
  union all select 'hz_'||y, 'halkarz_yil', 'bekliyor' from unnest(array[extract(year from current_date)::int, extract(year from current_date - 31)::int]) y group by y
  on conflict (ay) do update set durum='bekliyor', req=null;
  update public.ipo_istek set durum='bekliyor', req=null where kaynak='halkarz_detay' and durum='liste_bekliyor';
  select count(*) into v_n from public.ipo_istek where durum='bekliyor';
  return v_n;
end $function$;
