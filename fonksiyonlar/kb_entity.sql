CREATE OR REPLACE FUNCTION public.kb_entity(t text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare m text; v_code int;
begin
  if t is null or position('&' in t) = 0 then return t; end if;
  for m in select distinct (regexp_matches(t, '&#([xX]?[0-9A-Fa-f]{1,7});', 'g'))[1] loop
    begin
      if m ~* '^x' then v_code := ('x'||lpad(substr(m,2),8,'0'))::bit(32)::int; else v_code := m::int; end if;
      t := replace(t, '&#'||m||';', case when v_code in (160, 8194, 8195, 8201, 8239) then ' '
                                          when v_code in (8203, 8204, 8205, 65279) then ''
                                          when v_code between 32 and 1114111 and v_code not between 55296 and 57343 then chr(v_code)
                                          when v_code in (9,10) then chr(v_code) else ' ' end);
    exception when others then null;
    end;
  end loop;
  t := replace(replace(replace(replace(replace(t, '&nbsp;', ' '), '&ensp;', ' '), '&emsp;', ' '), '&thinsp;', ' '), '&zwsp;', '');
  t := replace(replace(replace(replace(t, '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&apos;', '''');
  t := replace(replace(replace(replace(t, '&rsquo;', '’'), '&lsquo;', '‘'), '&rdquo;', '”'), '&ldquo;', '“');
  t := replace(replace(replace(replace(t, '&mdash;', '—'), '&ndash;', '–'), '&bull;', '•'), '&middot;', '·');
  t := replace(replace(replace(replace(t, '&reg;', '®'), '&trade;', '™'), '&copy;', '©'), '&hellip;', '…');
  t := replace(replace(replace(replace(t, '&cent;', '¢'), '&euro;', '€'), '&pound;', '£'), '&sect;', '§');
  t := replace(replace(replace(replace(t, '&deg;', '°'), '&frac12;', '½'), '&frac14;', '¼'), '&frac34;', '¾');
  t := replace(replace(t, '&yen;', '¥'), '&amp;', '&');
  return t;
end $function$;
