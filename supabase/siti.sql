-- Sentài · i siti delle persone: quello che ci si legge, e le connessioni che ne nascono
-- Da eseguire nel progetto Supabase dopo domande.sql e iscrizione-diretta.sql. Si può rilanciare: non cancella niente.
--
-- Come funziona
--   1. Quando una scheda entra in archivio o cambia, il database sveglia subito la funzione «siti». In più ogni due minuti guarda se è rimasto
--      qualcosa da fare, per esempio un sito da rileggere (ogni 60 giorni). Se non c'è niente si ferma lì, senza spendere.
--   2. La funzione (supabase/functions/siti) apre i siti scritti nella scheda, cerca sul web nome e cognome, Claude ne ricava poche righe,
--      e poi confronta le persone, dà a ognuna i suoi tag e dice chi collegare e perché. Sul web si cerca solo chi ha accettato l'informativa che lo dice
--      (dal 30 dicembre 2026), o chi ha detto di sì in un altro modo: colonna web_si, da accendere a mano.
--      Quando una scheda cambia, le connessioni che aveva restano, tranne quelle che la scheda nuova smentisce. Anche quelle scritte o corrette a mano.
--   3. Le righe ricavate dal sito e dal web restano qui, chiuse da fuori: le usa la chat («chiedi»). Le connessioni, con il loro motivo, si leggono
--      dalla pagina con legami_pubblici().
-- Cancellando una scheda se ne vanno anche le righe del suo sito e le sue connessioni.

create extension if not exists pg_net;
create extension if not exists pg_cron;

create table if not exists public.siti (
  n bigint primary key references public.persone (n) on delete cascade,
  link text not null default '',                 -- i link com'erano quando sono stati letti: se cambiano si rilegge
  testo text not null default '' check (char_length(testo) <= 1200),
  temi text[] not null default '{}',
  fonti text[] not null default '{}',            -- le pagine lette
  esito text not null default 'niente' check (esito in ('letto', 'niente', 'errore', 'no')),   -- niente: solo social, sito vuoto o che non vuole essere letto. no: la persona si è opposta
  tentativi integer not null default 0,
  letta timestamptz not null default now(),
  collegata text                                 -- l'impronta della scheda quando sono state calcolate le connessioni
);
alter table public.siti enable row level security;      -- nessuna regola: da fuori non si legge e non si scrive
revoke all on public.siti from anon, authenticated;
-- quello che si è trovato cercando sul web nome e cognome, solo se si è sicuri che sia la stessa persona
alter table public.siti
  add column if not exists web_si boolean not null default false,       -- sì dato a mano, per chi si è aggiunto prima del 30 dicembre 2026
  add column if not exists web_testo text not null default '' check (char_length(web_testo) <= 1200),
  add column if not exists web_fonti text[] not null default '{}',
  add column if not exists web_esito text not null default '' check (web_esito in ('', 'trovato', 'niente', 'errore')),   -- niente: non c'è nulla, o non si è sicuri che sia la stessa persona
  add column if not exists web_tentativi integer not null default 0,
  add column if not exists web_letta timestamptz,
  add column if not exists web_per text;                                -- l'impronta della scheda quando si è cercato: se cambia si cerca di nuovo
-- i tag che si vedono nella scheda: da due a sei, ricavati da scheda, sito e web, con le stesse parole per tutti
alter table public.siti add column if not exists tag text[] not null default '{}' check (cardinality(tag) <= 8);
comment on table public.siti is 'Quello che Claude ha ricavato dai siti scritti nelle schede e dal web. Da fuori non si legge';

create table if not exists public.legami (
  a bigint not null references public.persone (n) on delete cascade,
  b bigint not null references public.persone (n) on delete cascade,
  perche text not null check (char_length(perche) between 3 and 160),
  forza integer not null default 1 check (forza between 0 and 3),   -- 0: tolto a richiesta, non si vede e non torna
  primary key (a, b),
  check (a < b)
);
create index if not exists legami_b on public.legami (b);
alter table public.legami enable row level security;    -- da fuori si passa solo da legami_pubblici()
revoke all on public.legami from anon, authenticated;
comment on table public.legami is 'Le connessioni trovate da Claude tra due schede, con il motivo';

-- una lettura alla volta, e non più di 60 giri al giorno: è il freno alla spesa se qualcuno manda schede a raffica
create table if not exists public.siti_turno (
  una boolean primary key default true check (una),
  fino timestamptz not null default '-infinity',
  giorno date not null default current_date,
  giri integer not null default 0
);
insert into public.siti_turno (una) values (true) on conflict (una) do nothing;
alter table public.siti_turno enable row level security;
revoke all on public.siti_turno from anon, authenticated;

-- ── che cosa c'è da fare ─────────────────────────────────────────────────────
-- La descrizione arriva a Claude solo per chi ha accettato un'informativa che ne parla, come in schede_per_domande().
-- Per gli altri valgono il nome e quello che c'è scritto sul loro sito.
drop function if exists public.siti_lavoro();
create function public.siti_lavoro()
returns table (n bigint, nome text, citta text, descrizione text, link text, testo text, temi text[], tag text[], web text, vicini bigint[], tentativi integer,
               impronta text, per text, da_leggere boolean, da_cercare boolean, da_collegare boolean)
language sql stable security definer set search_path = ''
as $$
  with v as (
    select p.n, p.nome, p.link, coalesce(p.vicini, '{}') as vicini, p.informativa ~ '^\d{4}-\d{2}-\d{2}$' and p.informativa collate "C" >= '2026-12-30' as cerca,
           case when c.ok then p.citta else '' end as citta,
           -- il ruolo solo se l'ha scritto o confermato la persona (iscrizione-diretta.sql)
           case when c.ok then concat_ws('. ', case when not p.ruolo_proposto then nullif(p.ruolo, '') end, nullif(p.descrizione, '')) else '' end as descrizione
      from public.persone p
      cross join lateral (select p.informativa ~ '^\d{4}-\d{2}-\d{2}$' and p.informativa collate "C" >= '2026-12-28' as ok) c
     where p.approvata
  ), s as (
    select v.*, w.per, coalesce(t.testo, '') as testo, coalesce(t.temi, '{}') as temi, coalesce(t.tag, '{}') as tag, coalesce(t.web_testo, '') as web,
           coalesce(t.tentativi, 0) as tentativi, t.collegata,
           (t.n is null or (t.esito <> 'no' and (t.link <> v.link
             or (t.esito = 'errore' and t.tentativi < 3 and t.letta < now() - interval '1 day')
             or (v.link <> '' and t.letta < now() - interval '60 days')))) as da_leggere,
           ((v.cerca or coalesce(t.web_si, false)) and coalesce(t.esito, '') <> 'no' and (t.web_letta is null or t.web_per is distinct from w.per
             or (t.web_esito = 'errore' and t.web_tentativi < 3 and t.web_letta < now() - interval '1 day')
             or t.web_letta < now() - interval '180 days')) as da_cercare
      from v
      cross join lateral (select md5(concat_ws('|', v.nome, v.citta, v.descrizione, v.link)) as per) w
      left join public.siti t on t.n = v.n
  ), i as (
    select s.*, md5(concat_ws('|', s.nome, s.citta, s.descrizione, s.testo, nullif(s.web, ''))) as impronta from s
  )
  select i.n, i.nome, i.citta, i.descrizione, i.link, i.testo, i.temi, i.tag, i.web, i.vicini, i.tentativi, i.impronta, i.per, i.da_leggere, i.da_cercare,
         not i.da_leggere and not i.da_cercare and i.collegata is distinct from i.impronta
    from i order by i.n limit 2000
$$;

create or replace function public.siti_prendi()
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  update public.siti_turno t
     set fino = now() + interval '4 minutes',
         giri = case when t.giorno = current_date then t.giri + 1 else 1 end,
         giorno = current_date
   where t.fino < now() and (t.giorno <> current_date or t.giri < 60);
  return found;
end;
$$;

create or replace function public.siti_lascia()
returns void language sql security definer set search_path = ''
as $$ update public.siti_turno set fino = '-infinity' where una $$;

create or replace function public.siti_salva(n bigint, link text, testo text, temi text[], fonti text[], esito text)
returns void language sql security definer set search_path = ''
as $$
  insert into public.siti as t (n, link, testo, temi, fonti, esito, tentativi, letta)
  values ($1, $2, $3, $4, $5, $6, case when $6 = 'errore' then 1 else 0 end, now())
  on conflict on constraint siti_pkey do update set
    -- un sito che oggi non risponde non fa perdere quello che si era letto, se i link sono gli stessi
    testo = case when excluded.esito = 'errore' and t.link = excluded.link then t.testo else excluded.testo end,
    temi  = case when excluded.esito = 'errore' and t.link = excluded.link then t.temi  else excluded.temi  end,
    fonti = case when excluded.esito = 'errore' and t.link = excluded.link then t.fonti else excluded.fonti end,
    tentativi = case when excluded.esito <> 'errore' then 0 when t.link = excluded.link then t.tentativi + 1 else 1 end,
    link = excluded.link, esito = excluded.esito, letta = excluded.letta
  where t.esito <> 'no'
$$;

create or replace function public.siti_web_salva(n bigint, per text, testo text, fonti text[], esito text)
returns void language sql security definer set search_path = ''
as $$
  insert into public.siti as t (n, web_per, web_testo, web_fonti, web_esito, web_tentativi, web_letta)
  values ($1, $2, $3, $4, $5, case when $5 = 'errore' then 1 else 0 end, now())
  on conflict on constraint siti_pkey do update set
    web_testo = case when excluded.web_esito = 'errore' and t.web_per = excluded.web_per then t.web_testo else excluded.web_testo end,
    web_fonti = case when excluded.web_esito = 'errore' and t.web_per = excluded.web_per then t.web_fonti else excluded.web_fonti end,
    web_tentativi = case when excluded.web_esito <> 'errore' then 0 when t.web_per = excluded.web_per then t.web_tentativi + 1 else 1 end,
    web_per = excluded.web_per, web_esito = excluded.web_esito, web_letta = excluded.web_letta
  where t.esito <> 'no'
$$;

-- i tag e le connessioni delle persone appena guardate si riscrivono tutti in un passo. Tra i nuovi la funzione rimanda anche i legami di prima che restano. fatte: [{"n":20,"impronta":"...","tag":["moda"]}]
create or replace function public.siti_collega(fatte jsonb, nuovi jsonb)
returns integer language plpgsql security definer set search_path = ''
as $$
declare
  chi bigint[] := array(select (x->>'n')::bigint from jsonb_array_elements(fatte) x);
  quanti integer;
begin
  delete from public.legami l where (l.a = any(chi) or l.b = any(chi)) and l.forza > 0;
  insert into public.legami (a, b, perche, forza)
  select least(v.a, v.b), greatest(v.a, v.b), left(v.perche, 160), least(greatest(coalesce(v.forza, 1), 1), 3)
    from jsonb_to_recordset(nuovi) as v (a bigint, b bigint, perche text, forza integer)
   where v.a <> v.b and (v.a = any(chi) or v.b = any(chi)) and char_length(v.perche) >= 3
     and exists (select 1 from public.persone p where p.n = v.a) and exists (select 1 from public.persone p where p.n = v.b)
  on conflict (a, b) do nothing;
  get diagnostics quanti = row_count;
  update public.siti t set collegata = x->>'impronta', tag = coalesce(array(select left(g, 30) from jsonb_array_elements_text(x->'tag') with ordinality as e(g, i) order by i limit 6), '{}') from jsonb_array_elements(fatte) x where t.n = (x->>'n')::bigint;
  return quanti;
end;
$$;

-- ── quello che legge la pagina ───────────────────────────────────────────────
-- fatte: le schede già confrontate da Claude. Se ce ne sono, la pagina mostra solo i legami qui sotto. Chi si è appena aggiunto li ha dopo un paio di minuti.
create or replace function public.legami_pubblici()
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'fatte', coalesce((select jsonb_agg(t.n order by t.n) from public.siti t join public.persone p on p.n = t.n
                        where p.approvata and t.collegata is not null), '[]'),
    'tag', coalesce((select jsonb_object_agg(t.n, t.tag) from public.siti t join public.persone p on p.n = t.n
                      where p.approvata and cardinality(t.tag) > 0), '{}'),
    'legami', coalesce((select jsonb_agg(jsonb_build_array(l.a, l.b, l.forza, l.perche) order by l.a, l.b) from public.legami l
                          join public.persone x on x.n = l.a and x.approvata
                          join public.persone y on y.n = l.b and y.approvata
                         where l.forza > 0), '[]'))
$$;

-- ── la sveglia ───────────────────────────────────────────────────────────────
-- La funzione «siti» risponde solo a chi conosce questo codice. Nasce qui, a caso, e resta nella cassaforte di Supabase (Vault).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'sentai_siti') then
    perform vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'sentai_siti', 'Codice con cui il database sveglia la funzione siti');
  end if;
end;
$$;

create or replace function public.siti_codice(codice text)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from vault.decrypted_secrets s where s.name = 'sentai_siti' and s.decrypted_secret = $1) $$;

create or replace function public.siti_sveglia()
returns boolean language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.siti_lavoro() w where w.da_leggere or w.da_cercare or w.da_collegare)
     or exists (select 1 from public.siti_turno t where t.fino > now() or (t.giorno = current_date and t.giri >= 60)) then
    return false;
  end if;
  perform net.http_post(
    url := 'https://cvhdhqjcsxaplzylhdww.supabase.co/functions/v1/siti',
    headers := jsonb_build_object('Content-Type', 'application/json',
      'x-codice', (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'sentai_siti')),
    body := '{}'::jsonb,
    timeout_milliseconds := 5000);   -- non si aspetta la risposta: la funzione va avanti da sola
  return true;
end;
$$;

-- una scheda che entra in archivio, o che cambia, si guarda subito. Se qualcosa va storto la scheda si salva lo stesso: ci pensa il giro dopo
create or replace function public.persone_siti()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  begin
    perform public.siti_sveglia();
  exception when others then null;
  end;
  return null;
end;
$$;
drop trigger if exists persone_siti on public.persone;
create trigger persone_siti after insert or update of nome, ruolo, citta, descrizione, link, approvata on public.persone
  for each row when (new.approvata) execute function public.persone_siti();

revoke all on function public.persone_siti(), public.siti_web_salva(bigint, text, text, text[], text), public.siti_lavoro(), public.siti_prendi(), public.siti_lascia(), public.siti_codice(text), public.siti_sveglia(),
  public.siti_salva(bigint, text, text, text[], text[], text), public.siti_collega(jsonb, jsonb), public.legami_pubblici()
  from public, anon, authenticated;
grant execute on function public.siti_web_salva(bigint, text, text, text[], text), public.siti_lavoro(), public.siti_prendi(), public.siti_lascia(), public.siti_codice(text),
  public.siti_salva(bigint, text, text, text[], text[], text), public.siti_collega(jsonb, jsonb) to service_role;
grant select on public.siti to service_role;
grant execute on function public.legami_pubblici() to anon, authenticated, service_role;

-- ── accendere e spegnere ─────────────────────────────────────────────────────
-- Accendere (una volta, quando la funzione «siti» è pubblicata):
--   select cron.schedule('sentai-siti', '*/2 * * * *', 'select public.siti_sveglia()');
-- Spegnere:
--   select cron.unschedule('sentai-siti');
--
-- Vedere che cosa è stato letto:
--   select p.n, p.nome, t.esito, t.testo, t.fonti, t.web_esito, t.web_testo, t.web_fonti from public.siti t join public.persone p using (n) order by n;
-- Rileggere un sito subito (NUMERO è la colonna n):
--   update public.siti set link = '' where n = NUMERO;
-- Cercare sul web una persona che si è aggiunta prima del 30 dicembre 2026, dopo che ha saputo della ricerca e non si è opposta:
--   update public.siti set web_si = true where n = NUMERO;
-- Quello che si è trovato sul web è sbagliato, o è di un omonimo: si toglie e non si cerca più finché la scheda non cambia:
--   update public.siti set web_testo = '', web_fonti = '{}', web_esito = 'niente', web_letta = 'infinity' where n = NUMERO;
--   delete from public.legami where NUMERO in (a, b) and forza > 0;   -- subito dopo: quelle nate da lì non devono restare, le altre si ricalcolano
-- Una persona non vuole che si legga il suo sito o che la si cerchi sul web (gli appunti si cancellano, i suoi legami si ricalcolano senza, il link resta nella scheda):
--   update public.siti set esito = 'no', testo = '', temi = '{}', tag = '{}', fonti = '{}', web_si = false, web_testo = '', web_fonti = '{}', web_esito = '' where n = NUMERO;
--   delete from public.legami where NUMERO in (a, b) and forza > 0;
-- Cambiare i tag di una persona (restano così finché la sua scheda o il suo sito non cambiano):
--   update public.siti set tag = '{moda,tessuti}' where n = NUMERO;
-- Togliere un legame per sempre (A è il numero più basso, B il più alto). Se l'aveva scelto una delle due persone, vedi anche iscrizione-diretta.sql:
--   update public.legami set forza = 0, perche = 'tolto' where a = A and b = B;
-- Vedere come ragiona su certe persone senza cambiare niente. Costa pochi centesimi a prova, al massimo quattro persone alla volta.
--   da_capo: come se non avessero ancora connessioni. solo_scheda: senza gli appunti dal sito e dal web, come mentre si aggiungono.
--   select net.http_post(url := 'https://cvhdhqjcsxaplzylhdww.supabase.co/functions/v1/siti',
--     headers := jsonb_build_object('Content-Type', 'application/json', 'x-codice', (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'sentai_siti')),
--     body := '{"prova": {"n": [NUMERO], "da_capo": true}}'::jsonb, timeout_milliseconds := 120000);
--   Dopo un minuto o due:  select r.content from net._http_response r order by r.id desc limit 1;
