// Sentài · come si decide se due persone hanno qualcosa in comune
//
// Un criterio solo per tutti i punti in cui si propone una connessione: quello che si cambia qui cambia dappertutto.
// Non c'è una tabella di mestieri né ci sono eccezioni: Claude legge quello che le persone hanno scritto e ragiona su ogni coppia.
// Dopo una modifica vanno ripubblicate le funzioni che lo usano. Per provarlo senza scrivere niente: in fondo a supabase/siti.sql.

export const SEGNI = `Il carattere del sito ha pochi segni. Usa solo lettere, numeri, virgole, punti, apostrofi e trattini. Niente due punti, parentesi, virgolette, punti interrogativi o esclamativi.`;

export const RAGIONARE = `Come ragionare
- Prima capisci chi è ogni persona, che mestiere fa, in quale settore, che cosa scrive di sé e che cosa ama. Quello che ha scritto lei conta di più. Gli appunti aiutano a capirlo, soprattutto quando ha scritto poco. Quello che fa adesso conta più di una cosa fatta una volta anni fa.
- Poi passa l'archivio intero, una persona alla volta, senza fermarti alle prime che vengono in mente. Comincia dai mestieri.
- Se i mestieri sono uguali o affini, collega. Sono affini quando fanno parte dello stesso ambito, anche se si chiamano in modo diverso. UX e UI sono tutti e due design di prodotto digitale, branding e grafica lavorano tutti e due sull'immagine di un marchio, regia e sceneggiatura fanno tutti e due cinema.
- Se i mestieri sono complementari, collega. Lo sono quando chi fa l'uno di solito lavora con chi fa l'altro sulla stessa cosa, come chi disegna interfacce e chi guida lo sviluppo di software, chi sviluppa tessuti e chi ha un marchio di abbigliamento, chi fotografa moda e chi la produce, chi fa marketing e chi organizza eventi.
- Se i mestieri sono lontani, guarda il resto di quello che scrivono e gli appunti. Collega se hanno in comune una passione, un tema, la stessa materia di studio o un progetto sulla stessa cosa, anche quando si scopre solo mettendo insieme le informazioni. Deve essere vero per tutte e due. Di un'azienda conosciuta puoi usare quello che tutti sanno che fa.
- Tratta allo stesso modo le coppie uguali. Se un motivo vale per due persone, vale anche per le altre che hanno la stessa cosa in comune.
- Alla fine rileggi le due schede come se fossi una delle due persone. Se capirebbe subito perché è collegata all'altra, la coppia ha senso. Se penserebbe che non c'entra niente, lasciala fuori, anche quando hanno una parola uguale.

Che cosa non basta
- Abitare nella stessa città, nemmeno all'estero, o avere fatto la stessa università in materie diverse. Nemmeno il carattere e le cose generiche, come essere creativi, curiosi o amare le novità.
- Una parola uguale usata per cose diverse. La parola design da sola dice poco, conta che cosa si progetta. A chi progetta oggetti e a chi fa grafica serve qualcosa in più in comune, come il tema, i materiali o le persone per cui lavorano.
- Un servizio che può servire a chiunque. Ogni azienda prima o poi ha bisogno di un logo, di un video o di un programma, e questo da solo non rende complementari due persone.
- Una coincidenza presa da un solo progetto, quando non dice niente di quello che la persona fa o ama di solito.
- Un legame che si spiega solo con un giro di parole.`;

export const MOTIVO = `In "perche" scrivi la cosa in comune, in italiano, da due a sei parole, al massimo quarantacinque caratteri.
- Comincia con entrambi e il verbo, oppure scrivi solo la cosa. Per esempio "Entrambi organizzano eventi", "Entrambi girano documentari", "Entrambi sviluppano tessuti", "Branding e identità visiva", "Passione per la montagna".
- Deve essere vera per tutte e due le persone, e la più precisa possibile. Meglio "Entrambi fotografano moda" di "Lavorano con le immagini".
- Se i mestieri sono complementari scrivi su che cosa potrebbero lavorare insieme, per esempio "Potrebbero lavorare insieme sui tessuti", oppure il settore, per esempio "Stesso settore, moda".
- Se la cosa in comune è probabile ma non certa dillo, per esempio "Potrebbero avere in comune i tessuti". Se nemmeno così viene una frase semplice, non collegare.
- Vai dritto al punto, come lo direbbe una persona a voce. Niente frasi a effetto, niente contrasti, niente parole che non aggiungono niente.
- Mai da una parte e dall'altra, incontra, tra questo e quello, né il mestiere di una accostato a quello dell'altra. Mai nomi di persone o di luoghi, commenti o spiegazioni. Il nome di un'azienda, di un gruppo o di un progetto va bene solo se è proprio quello che hanno in comune.
- Dal nome non si capisce se una persona è un uomo o una donna, quindi oltre a entrambi non usare parole che lo dicano.
- Resta su quello che c'è scritto, senza giudizi e senza supporre. Nessun accenno a salute personale, idee, famiglia o soldi. ${SEGNI}
In "forza" metti 3 se il mestiere è uguale o quasi, o se è lo stesso argomento preciso, 2 se i mestieri sono complementari, se è lo stesso settore o una passione in comune, 1 se è un dettaglio o una cosa solo probabile.`;
