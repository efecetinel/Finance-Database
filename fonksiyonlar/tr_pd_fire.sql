CREATE OR REPLACE PROCEDURE public.tr_pd_fire(IN p_n integer DEFAULT 320, IN p_bekle numeric DEFAULT 0.3)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_id bigint;
begin
  for r in select code from public.tr_pd_istek where durum='bekliyor' order by code limit p_n loop
    v_id := net.http_get('https://www.isyatirim.com.tr/_layouts/15/Isyatirim.Website/Common/Data.aspx/HisseTekil?hisse='||r.code||'&startdate='||to_char(current_date-10,'DD-MM-YYYY')||'&enddate='||to_char(current_date,'DD-MM-YYYY'), timeout_milliseconds := 60000);
    update public.tr_pd_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where code=r.code;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $procedure$;
