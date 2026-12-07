CREATE OR REPLACE FUNCTION public.kb_ath_yukle(p text)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare n int; n_var int; n_cik int;
begin
  create temp table _l on commit drop as
  select split_part(x,',',1)::bigint pt, case when length(split_part(x,',',2)) = 6 then to_date(split_part(x,',',2), 'YYMMDD') else split_part(x,',',2)::date end bg from unnest(string_to_array(p, ';')) x where x <> '';
  select count(*) into n_var from _l l where exists (select 1 from kazanc_bulten b where b.permaticker = l.pt and b.d0d between l.bg and l.bg + 4 and b.durum = 'tamam');
  select count(*) into n_cik from _l l where not exists (select 1 from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null);
  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, asama, adim, durum, deneme)
  select l.pt, l.bg, (select t.cik from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null limit 1), null, 4, 'acc_ara', 'bekliyor', 0
  from _l l
  where not exists (select 1 from kazanc_bulten b where b.permaticker = l.pt and b.d0d between l.bg and l.bg + 4 and b.durum = 'tamam')
    and exists (select 1 from sh_tickers2 t where t.permaticker = l.pt and t.cik is not null)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('liste', (select count(*) from _l), 'zaten_var', n_var, 'cik_yok', n_cik, 'kuyruga', n);
end $function$;
