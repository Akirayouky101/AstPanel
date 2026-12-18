(function () {
    'use strict';
    window.VerificationAccess = {
        async allowed(client) {
            const { data, error } = await client.rpc('can_access_verifiche');
            if (error) throw error;
            return data === true;
        },
        async refreshMenu() {
            const links = document.querySelectorAll('[data-verifiche-link]');
            links.forEach(link => { link.hidden = true; link.style.display = 'none'; });
            try {
                const allowed = await this.allowed(window.supabaseClient);
                links.forEach(link => { link.hidden = !allowed; link.style.display = allowed ? '' : 'none'; });
            } catch (error) {
                console.error('Impossibile verificare l’abilitazione Verifiche:', error);
                links.forEach(link => { link.title = 'Abilitazione non verificabile: ricaricare la pagina.'; });
            }
        }
    };
    document.addEventListener('DOMContentLoaded', () => {
        if (!document.querySelector('[data-verifiche-link]')) return;
        window.VerificationAccess.refreshMenu();
        window.addEventListener('focus', () => window.VerificationAccess.refreshMenu());
        setInterval(() => window.VerificationAccess.refreshMenu(), 30000);
    });
})();
