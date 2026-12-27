-- Sentài · le nuove registrazioni con email sono chiuse
--
-- Perché. Dal 27 dicembre 2026 ci si aggiunge all'archivio in un passo solo, senza mail di conferma (iscrizione-diretta.sql).
-- La pagina non crea più utenti, ma Supabase da fuori accettava ancora richieste di registrazione: chiunque poteva far partire
-- una mail di conferma a nome di Sentài verso un indirizzo qualsiasi, e quell'indirizzo restava tra gli utenti fino alla
-- pulizia dei trenta giorni. Sono dati di persone che il sito non l'hanno mai aperto.
--
-- Cosa fa. Rifiuta ogni utente nuovo, prima che venga salvato e prima che parta la mail. Chi c'è già non viene toccato:
-- le schede di prima, le pulizie notturne e le cancellazioni continuano come sempre.
--
-- È il rimedio messo dal database perché il 27 dicembre 2026 il pannello non era raggiungibile. La strada ordinaria è
-- l'interruttore del pannello: Authentication, «Allow new users to sign up». Si possono tenere tutti e due.
-- Con questo blocco attivo l'interruttore del pannello può risultare ancora acceso: non vuol dire che le registrazioni siano aperte.
--
-- Lanciato sul database vero il 27 dicembre 2026 dalla sessione privacy, su richiesta di Marco. Si può rilanciare senza danni.

create or replace function public.registrazioni_chiuse()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Sentài: le nuove registrazioni con email sono chiuse. Vedi supabase/registrazioni-chiuse.sql'
    using errcode = '42501';
end;
$$;

comment on function public.registrazioni_chiuse() is
  'Rifiuta ogni utente nuovo in auth.users finché l''iscrizione è diretta. Per riaprire: supabase/registrazioni-chiuse.sql';

revoke all on function public.registrazioni_chiuse() from public, anon, authenticated;

drop trigger if exists registrazioni_chiuse on auth.users;
create trigger registrazioni_chiuse
  before insert on auth.users
  for each row execute function public.registrazioni_chiuse();


-- ══════════════ PER RIAPRIRE ══════════════
-- Serve solo il giorno in cui torna la conferma per mail (POSTA a true in index.html). Prima di riaprire va rimessa
-- nell'informativa la parte sulla mail di conferma, con una PRIV_V nuova: vedi PRIVACY.md.
--
--   drop trigger if exists registrazioni_chiuse on auth.users;
--   drop function if exists public.registrazioni_chiuse();


-- ══════════════ PER CONTROLLARE ══════════════
-- Deve rispondere una riga con il nome del blocco. Se non risponde niente, le registrazioni sono aperte.
--
--   select tgname from pg_trigger where tgrelid = 'auth.users'::regclass and not tgisinternal;
