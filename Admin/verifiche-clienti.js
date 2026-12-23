(function (root) {
    'use strict';

    function typeOf(client) {
        return String(client.tipo_cliente || client.tipoCliente || 'privato').trim().toLowerCase();
    }

    function nameOf(client, sector) {
        return sector === 'privato'
            ? [client.nome, client.cognome].filter(Boolean).join(' ') || client.ragione_sociale || ''
            : client.ragione_sociale || [client.nome, client.cognome].filter(Boolean).join(' ');
    }

    function addressOf(client, prefix = '') {
        const street = client[`${prefix}indirizzo`] || '';
        const city = [client[`${prefix}cap`], client[`${prefix}citta`]].filter(Boolean).join(' ');
        const province = client[`${prefix}provincia`];
        return [street, [city, province ? `(${province})` : ''].filter(Boolean).join(' ')].filter(Boolean).join(', ');
    }

    function match(client, sector, query) {
        if (typeOf(client) !== sector) return false;
        const text = [nameOf(client, sector), client.partita_iva, client.codice_fiscale, client.indirizzo]
            .filter(Boolean).join(' ').toLocaleLowerCase('it');
        return text.includes(query.trim().toLocaleLowerCase('it'));
    }

    function snapshot(client, sector) {
        return {
            nome: sector === 'privato' ? client.nome || (!client.cognome ? client.ragione_sociale || '' : '') : '',
            cognome: sector === 'privato' ? client.cognome || '' : '',
            ragione_sociale: sector === 'azienda' ? client.ragione_sociale || '' : '',
            partita_iva: sector === 'azienda' ? client.partita_iva || '' : '',
            referente: sector === 'azienda' ? [client.nome_referente, client.cognome_referente].filter(Boolean).join(' ') : '',
            sede_legale: sector === 'azienda' ? addressOf(client, 'sede_legale_') : '',
            luogo_nome: '',
            indirizzo: addressOf(client)
        };
    }

    function sitesFor(clients, clientId) {
        return clients.filter(c => typeOf(c) === 'struttura'
            && (c.soggetto_id === clientId || (!c.soggetto_id && c.azienda_id === clientId)));
    }

    function placesFor(clients, clientId, siteId) {
        return clients.filter(c => typeOf(c) === 'luogo'
            && (c.soggetto_id === clientId || (!c.soggetto_id && c.azienda_id === clientId))
            && (!c.sede_id || c.sede_id === siteId));
    }

    root.VerificheClienti = { typeOf, nameOf, addressOf, match, snapshot, sitesFor, placesFor };
})(typeof window === 'undefined' ? globalThis : window);
