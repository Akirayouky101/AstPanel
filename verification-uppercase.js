(function (root) {
    'use strict';

    function text(value) {
        return typeof value === 'string' ? value.toLocaleUpperCase('it-IT') : value;
    }

    function fields(value, keys) {
        const result = { ...value };
        keys.forEach(key => {
            if (Object.prototype.hasOwnProperty.call(result, key)) result[key] = text(result[key]);
        });
        return result;
    }

    function input(element) {
        const original = element.value;
        const upper = text(original);
        if (upper === original) return;
        const start = element.selectionStart;
        const end = element.selectionEnd;
        element.value = upper;
        if (start !== null && end !== null) {
            element.setSelectionRange(text(original.slice(0, start)).length, text(original.slice(0, end)).length);
        }
    }

    function bind(container, selector) {
        container.addEventListener('input', event => {
            if (typeof event.target.matches !== 'function' || !event.target.matches(selector)) return;
            if (event.isComposing) {
                event.stopImmediatePropagation();
                return;
            }
            input(event.target);
        }, true);
        container.addEventListener('compositionend', event => {
            if (typeof event.target.matches !== 'function' || !event.target.matches(selector)) return;
            input(event.target);
            event.target.dispatchEvent(new Event('input', { bubbles: true }));
        }, true);
    }

    root.VerificationUppercase = { text, fields, input, bind };
})(typeof window === 'undefined' ? globalThis : window);
