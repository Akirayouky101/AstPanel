(function (root) {
    'use strict';

    function create(snapshot) {
        let saved = null;
        const capture = () => JSON.stringify(snapshot());
        const isDirty = () => saved !== null && capture() !== saved;

        root.addEventListener('beforeunload', event => {
            if (!isDirty()) return;
            event.preventDefault();
            event.returnValue = 'Ci sono modifiche non salvate.';
        });

        return {
            capture,
            start() { saved = capture(); },
            markSaved(value) { saved = value; },
            stop() { saved = null; },
            isDirty,
            confirmLeave() {
                return !isDirty() || root.confirm('Ci sono modifiche non salvate. Vuoi uscire e perderle?');
            }
        };
    }

    root.VerificationLeaveGuard = { create };
})(typeof window === 'undefined' ? globalThis : window);
