CREATE OR REPLACE PROCEDURE public.haber_er_fire(IN p_n integer, IN p_bekle numeric DEFAULT 6)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_key text; v_i int := 0; v_kalan int;
begin
  select value into v_key from public.runner_settings where key='newsapi_key';
  select nullif(value,'')::int into v_kalan from public.runner_settings where key='newsapi_kalan';
  if v_kalan is not null and v_kalan < 200 then raise notice 'kalan token % < 200, gönderilmedi', v_kalan; return; end if;
  for r in select id, kw, d1, d2 from public.haber_er_sorgu where durum='bekliyor' order by id limit p_n loop
    update public.haber_er_sorgu set req = net.http_get(
      'https://eventregistry.org/api/v1/article/getArticles?apiKey='||v_key||'&resultType=articles&lang=eng&articlesSortBy=date&articlesCount=100&includeArticleBody=false&dataType=news&dataType=pr&'
      ||public.haber_er_kwq(r.kw)||'&dateStart='||r.d1||'&dateEnd='||r.d2, timeout_milliseconds := 60000),
      at=now(), durum='gonderildi', deneme=deneme+1 where id=r.id;
    v_i := v_i + 1;
    if v_i % 3 = 0 then commit; perform pg_sleep(p_bekle); end if;
  end loop;
  commit;
end $procedure$;
