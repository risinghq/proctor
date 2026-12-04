const MESSAGES = {
    es: {
        heading: 'Consola de proctor', pdf: 'PDF', title: 'Título', opens: 'Abre', closes: 'Cierra',
        folders: 'Carpetas de los equipos (separadas por comas)', folderExample: 'Dispositivo 01, Dispositivo 02',
        publish: 'Publicar horario', startNow: 'Empezar ahora', closeNow: 'Cerrar ahora', recheck: 'Revisar la carpeta compartida',
        device: 'Equipo', lastSeen: 'Última señal', phase: 'Fase', version: 'Versión del PDF', lockdown: 'Bloqueo',
        offset: 'Desfase del reloj', flags: 'Avisos', never: 'nunca', ago: 'hace {n} s', tooLarge: 'El PDF supera los 20 MB.',
        published: 'Publicado.', publishFailed: 'No se pudo publicar:', rechecked: 'Carpeta compartida revisada.',
        recheckFailed: 'No se pudo revisar la carpeta compartida:'
    },
    en: {
        heading: 'proctor console', pdf: 'PDF', title: 'Title', opens: 'Opens', closes: 'Closes',
        folders: 'Device folders (comma separated)', folderExample: 'Device 01, Device 02',
        publish: 'Publish schedule', startNow: 'Start now', closeNow: 'Close now', recheck: 'Recheck share',
        device: 'Device', lastSeen: 'Last seen', phase: 'Phase', version: 'PDF version', lockdown: 'Lockdown',
        offset: 'Clock offset', flags: 'Flags', never: 'never', ago: '{n} s ago', tooLarge: 'PDF exceeds 20 MB.',
        published: 'Published.', publishFailed: 'Publication failed:', rechecked: 'Share checked.',
        recheckFailed: 'Share check failed:'
    }
};
const text = MESSAGES[document.documentElement.lang];
const session = document.querySelector('meta[name="proctor-session"]').content;
const field = function(id) { return document.getElementById(id); };

document.title = text.heading;
document.querySelectorAll('[data-text]').forEach(function(element) { element.textContent = text[element.dataset.text]; });
field('folders').placeholder = text.folderExample;

function localTime(date) {
    return new Date(date.getTime() - date.getTimezoneOffset() * 60000).toISOString().slice(0, 19);
}

// The server answers in English; the page words success itself and keeps the
// server's text as the detail of a failure.
async function post(path, body, result, success, failure) {
    try {
        const headers = { 'X-Proctor-Session': session };
        if (body) headers['Content-Type'] = 'application/json';
        const response = await fetch(path, { method: 'POST', headers: headers, body: body });
        const detail = await response.text();
        result.textContent = response.ok ? success : failure + ' ' + detail;
    } catch (error) { result.textContent = failure + ' ' + error.message; }
}

function readBase64(file) {
    return new Promise(function(resolve, reject) {
        const reader = new FileReader();
        reader.onload = function() { resolve(reader.result.split(',')[1]); };
        reader.onerror = function() { reject(reader.error); };
        reader.readAsDataURL(file);
    });
}

field('start-now').addEventListener('click', function() {
    field('opens').value = localTime(new Date());
    field('publish').requestSubmit();
});
field('close-now').addEventListener('click', function() {
    const now = new Date();
    const opens = field('opens');
    if (!opens.value || new Date(opens.value) >= now) opens.value = localTime(new Date(now.getTime() - 60000));
    field('closes').value = localTime(now);
    field('publish').requestSubmit();
});
field('recover').addEventListener('click', async function() {
    await post('/recover', undefined, field('recovery-result'), text.rechecked, text.recheckFailed);
    poll();
});
field('publish').addEventListener('submit', async function(event) {
    event.preventDefault();
    const result = field('publish-result');
    const file = field('pdf').files[0];
    if (file.size > 20 * 1024 * 1024) { result.textContent = text.tooLarge; return; }
    const body = JSON.stringify({
        pdf: await readBase64(file),
        title: field('title').value,
        opensAt: new Date(field('opens').value).toISOString(),
        closesAt: new Date(field('closes').value).toISOString(),
        folders: field('folders').value.split(',').map(function(x) { return x.trim(); })
    });
    await post('/publish', body, result, text.published, text.publishFailed);
});

function ago(iso) {
    if (!iso) return text.never;
    const seconds = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
    return text.ago.replace('{n}', seconds);
}

function showRows(rows) {
    const body = field('rows');
    body.textContent = '';
    rows.forEach(function(row) {
        const tr = document.createElement('tr');
        if (row.flags.length > 0) tr.className = 'problem';
        const cells = [
            row.device,
            ago(row.lastSeen),
            row.phase || '-',
            row.pdfVersion ? row.pdfVersion.substring(0, 8) : '-',
            row.lockdownMode || '-',
            (row.clockOffset >= 0 ? '+' : '') + row.clockOffset + ' s'
        ];
        cells.forEach(function(value, i) {
            const td = document.createElement('td');
            td.textContent = value;
            if (i === 1 || i === 5) td.className = 'num';
            tr.appendChild(td);
        });
        const flags = document.createElement('td');
        row.flags.forEach(function(name) {
            const span = document.createElement('span');
            span.className = 'flag';
            span.textContent = name;
            flags.appendChild(span);
        });
        tr.appendChild(flags);
        body.appendChild(tr);
    });
}

function poll() {
    fetch('/devices', { cache: 'no-store' })
        .then(function(response) { return response.ok ? response.json() : []; })
        .then(showRows)
        .catch(function() {});
}
poll();
setInterval(poll, 2000);
