CREATE OR REPLACE FUNCTION public.tr_kap_fr_gece_fire()
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare r record; v_id bigint; d0 date := (now() at time zone 'Europe/Istanbul')::date - 10; d1 date := (now() at time zone 'Europe/Istanbul')::date;
begin
  for r in select unnest(array['','IGS']) mt loop
    v_id := net.http_post(url:='https://www.kap.org.tr/tr/api/disclosure/members/byCriteria',
      body:=jsonb_build_object('fromDate',to_char(d0,'YYYY-MM-DD'),'toDate',to_char(d1,'YYYY-MM-DD'),'memberType',r.mt,'mkkMemberOidList','[]'::jsonb,'subjectList','[]'::jsonb,'disclosureClass','FR'),
      headers:='{"Content-Type":"application/json","Accept":"application/json"}'::jsonb, timeout_milliseconds:=120000);
    insert into tr_kap_fr_gece_q(mt,d0,d1,rid,at,durum,n,hata) values (r.mt,d0,d1,v_id,now(),'gonderildi',null,null)
      on conflict (mt) do update set d0=excluded.d0, d1=excluded.d1, rid=excluded.rid, at=excluded.at, durum='gonderildi', n=null, hata=null;
  end loop;
  return 'gonderildi '||d0||'..'||d1;
end $function$;
