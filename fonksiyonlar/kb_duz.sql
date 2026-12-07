CREATE OR REPLACE FUNCTION public.kb_duz(h text, p_txt boolean DEFAULT false)
 RETURNS text
 LANGUAGE plpgsql
AS $function$
declare t text; v_out text;
begin
  if h is null then return null; end if;
  t := replace(h, E'\r', '');
  t := regexp_replace(t, '<DOCUMENT>.*?<TEXT>', '', 'i');
  if not p_txt then
    t := regexp_replace(t, '<!--.*?-->', ' ', 'g');
    t := regexp_replace(t, '<script.*?</script>', ' ', 'gi');
    t := regexp_replace(t, '<style.*?</style>', ' ', 'gi');
    t := regexp_replace(t, '<head[ >].*?</head>', ' ', 'gi');
    t := regexp_replace(t, '<ix:header.*?</ix:header>', ' ', 'gi');
    t := regexp_replace(t, '\s+', ' ', 'g');
    t := regexp_replace(t, '</t[dh]\s*>', E'\t', 'gi');
    t := regexp_replace(t, '<\s*/?\s*(br|p|div|tr|li|h[1-6]|table|hr|ul|ol|center|blockquote|pre)\M[^>]*>', E'\n', 'gi');
    t := regexp_replace(t, '<[^>]*>', '', 'g');
  else
    t := regexp_replace(t, '<\s*/?\s*(PAGE|DOCUMENT|TYPE|SEQUENCE|FILENAME|DESCRIPTION|TEXT|S|C|CAPTION|FN|TABLE)\M[^>]*>', E'\n', 'gi');
  end if;
  t := public.kb_entity(t);
  t := replace(replace(replace(t, chr(160), ' '), chr(8203), ''), chr(65279), '');
  with l as (
    select i, case when p_txt then trim(regexp_replace(regexp_replace(x, E'\t', ' ', 'g'), ' {3,}', ' | ', 'g'))
                   else array_to_string(array(select trim(regexp_replace(c, ' +', ' ', 'g')) from unnest(string_to_array(x, E'\t')) c where trim(c) <> ''), ' | ') end y
    from unnest(string_to_array(t, E'\n')) with ordinality u(x, i)
  ), l2 as (
    select i, regexp_replace(regexp_replace(regexp_replace(regexp_replace(y, '\$ \| ', '$', 'g'), ' \| %', '%', 'g'), ' \| \)', ')', 'g'), '\( \| ', '(', 'g') y from l
    where y <> '' and y !~* '^[-–— ]*(page[ ]*)?[0-9]{1,3}([ ]*(of|/)[ ]*[0-9]{1,3})?[-–— ]*$'
  ), l3 as (
    select i, y, count(*) over (partition by y) k, row_number() over (partition by y order by i) rn from l2
  )
  select string_agg(y, E'\n' order by i) into v_out from l3
  where not (k >= 3 and rn > 1 and y !~ '[0-9]' and char_length(y) >= 4);
  return v_out;
end $function$;
