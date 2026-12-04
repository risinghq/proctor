const MESSAGES = {
    es: {
        heading: 'Consola de proctor', current: 'Publicado ahora', newExam: 'Publicar un examen',
        pdf: 'PDF', title: 'Título', opens: 'Abre', closes: 'Cierra',
        folders: 'Carpetas de los equipos (separadas por comas)', folderExample: 'Dispositivo 01, Dispositivo 02',
        publish: 'Publicar horario', startNow: 'Empezar ahora', closeNow: 'Cerrar ahora', recheck: 'Revisar la carpeta compartida',
        device: 'Equipo', lastSeen: 'Última señal', phase: 'Fase', version: 'Versión del PDF', lockdown: 'Bloqueo',
        offset: 'Desfase del reloj', flags: 'Avisos', never: 'nunca', ago: 'hace {n} s', tooLarge: 'El PDF supera los 20 MB.',
        published: 'Publicado.', publishFailed: 'No se pudo publicar:', rechecked: 'Carpeta compartida revisada.',
        recheckFailed: 'No se pudo revisar la carpeta compartida:',
        nothing: 'No hay ningún examen publicado.', unreadable: 'No se puede leer el horario. Publique de nuevo.',
        listFailed: 'No se puede leer lo publicado:', times: 'Abre {opens}. Cierra {closes}.',
        confirmStart: '¿Empezar ahora "{title}" en {n} equipo(s)? Lo reciben en un minuto como máximo.',
        confirmClose: '¿Cerrar ahora "{title}" en {n} equipo(s)? Lo reciben en un minuto como máximo.',
        started: 'Inicio publicado.', closed: 'Cierre publicado.', changeFailed: 'No se pudo cambiar el horario:',
        stale: 'La consola no responde. Los datos de la tabla son de las {time}.',
        neverAnswered: 'La consola no responde. Revise la ventana de PowerShell de la consola.',
        phases: { waiting: 'en espera', open: 'abierto', closed: 'cerrado', error: 'error', none: 'sin horario' },
        advice: {
            'offline': 'Sin señal del equipo. Revise que esté encendido y conectado.',
            'page-silent': 'La pantalla del examen no responde. Vaya al equipo.',
            'rebooted': 'El equipo se reinició. Revise la pantalla del estudiante.',
            'duplicate': 'Dos equipos usan este número. Corrija la instalación de uno.',
            'wrong-version': 'Tiene un PDF distinto al de la mayoría.',
            'publication-pending': 'Todavía no tiene lo último publicado. Tarda hasta un minuto.',
            'publication-unknown': 'La consola no puede leer la carpeta compartida. Use "Revisar la carpeta compartida".',
            'schedule-error': 'El horario es inválido. Publique de nuevo.',
            'sync-error': 'Falló la última copia del examen. Revise la red del equipo.',
            'sync-unknown': 'El equipo aún no informa si copió el examen.',
            'clock-offset': 'El reloj del equipo difiere en 30 s o más. El examen usa la hora de la consola.'
        }
    },
    en: {
        heading: 'proctor console', current: 'Published now', newExam: 'Publish an exam',
        pdf: 'PDF', title: 'Title', opens: 'Opens', closes: 'Closes',
        folders: 'Device folders (comma separated)', folderExample: 'Device 01, Device 02',
        publish: 'Publish schedule', startNow: 'Start now', closeNow: 'Close now', recheck: 'Recheck share',
        device: 'Device', lastSeen: 'Last seen', phase: 'Phase', version: 'PDF version', lockdown: 'Lockdown',
        offset: 'Clock offset', flags: 'Flags', never: 'never', ago: '{n} s ago', tooLarge: 'PDF exceeds 20 MB.',
        published: 'Published.', publishFailed: 'Publication failed:', rechecked: 'Share checked.',
        recheckFailed: 'Share check failed:',
        nothing: 'No exam is published.', unreadable: 'The schedule cannot be read. Publish it again.',
        listFailed: 'Cannot read what is published:', times: 'Opens {opens}. Closes {closes}.',
        confirmStart: 'Start "{title}" now on {n} computer(s)? They receive it within a minute.',
        confirmClose: 'Close "{title}" now on {n} computer(s)? They receive it within a minute.',
        started: 'Start published.', closed: 'Close published.', changeFailed: 'Could not change the schedule:',
        stale: 'The console is not answering. The table shows {time}.',
        neverAnswered: 'The console is not answering. Check the console PowerShell window.',
        phases: { waiting: 'waiting', open: 'open', closed: 'closed', error: 'error', none: 'unscheduled' },
        advice: {
            'offline': 'No signal from the computer. Check that it is on and connected.',
            'page-silent': 'The exam screen is not responding. Go to the computer.',
            'rebooted': 'The computer restarted. Check the student screen.',
            'duplicate': 'Two computers use this number. Fix the install on one.',
            'wrong-version': 'Its PDF differs from most computers.',
            'publication-pending': 'It does not have the latest publication yet. This takes up to a minute.',
            'publication-unknown': 'The console cannot read the share. Use "Recheck share".',
            'schedule-error': 'The schedule is invalid. Publish again.',
            'sync-error': 'The last exam copy failed. Check the computer\'s network.',
            'sync-unknown': 'The computer has not reported an exam copy yet.',
            'clock-offset': 'The computer clock is off by 30 s or more. The exam uses the console time.'
        }
    }
};
const language = document.documentElement.lang;
const text = MESSAGES[language];
const session = document.querySelector('meta[name="proctor-session"]').content;
const field = function(id) { return document.getElementById(id); };

document.title = text.heading;
document.querySelectorAll('[data-text]').forEach(function(element) { element.textContent = text[element.dataset.text]; });
field('folders').placeholder = text.folderExample;

function fill(template, values) {
    return template.replace(/\{(\w+)\}/g, function(match, name) { return values[name]; });
}

function clockTime(date) {
    return date.toLocaleTimeString(language, { hour: '2-digit', minute: '2-digit' });
}

function dayTime(iso) {
    return new Date(iso).toLocaleString(language, { dateStyle: 'short', timeStyle: 'short' });
}

function add(parent, tag, content, className) {
    const element = document.createElement(tag);
    element.textContent = content;
    if (className) element.className = className;
    parent.appendChild(element);
    return element;
}

// A request that hangs counts as no answer.
async function get(path) {
    const abort = new AbortController();
    const timer = setTimeout(function() { abort.abort(); }, 10000);
    try {
        const response = await fetch(path, { cache: 'no-store', signal: abort.signal });
        const body = await response.text();
        if (!response.ok) throw new Error(body || response.status);
        return JSON.parse(body);
    } finally { clearTimeout(timer); }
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

async function reschedule(exam, action) {
    const question = action === 'start' ? text.confirmStart : text.confirmClose;
    if (!confirm(fill(question, { title: exam.title, n: exam.folders.length }))) return;
    document.querySelectorAll('#exams button').forEach(function(button) { button.disabled = true; });
    await post('/reschedule', JSON.stringify({ id: exam.id, action: action }), field('exams-result'),
        action === 'start' ? text.started : text.closed, text.changeFailed);
    await loadExams();
}

// Start applies to an exam that has not opened, close to one that has not closed.
function updateExamButtons() {
    document.querySelectorAll('#exams button').forEach(function(button) {
        button.disabled = Date.now() >= Number(button.dataset.until);
    });
}

function showExams(exams) {
    const list = field('exams');
    list.textContent = '';
    field('exams-note').textContent = exams.length ? '' : text.nothing;
    exams.forEach(function(exam) {
        const item = add(list, 'li', '');
        add(item, 'strong', exam.title || exam.id.substring(0, 8));
        add(item, 'span', exam.opensAt
            ? fill(text.times, { opens: dayTime(exam.opensAt), closes: dayTime(exam.closesAt) })
            : text.unreadable);
        add(item, 'span', exam.folders.join(', '), 'folders');
        if (!exam.opensAt) return;
        [['start', text.startNow, exam.opensAt], ['close', text.closeNow, exam.closesAt]].forEach(function(spec) {
            const button = add(item, 'button', spec[1], spec[0]);
            button.type = 'button';
            button.dataset.until = new Date(spec[2]).getTime();
            button.addEventListener('click', function() { reschedule(exam, spec[0]); });
        });
    });
    updateExamButtons();
}

async function loadExams() {
    try {
        const published = await get('/publication');
        showExams(published.exams);
        const folders = field('folders');
        if (!folders.value) folders.value = published.folders.join(', ');
    } catch (error) {
        field('exams').textContent = '';
        field('exams-note').textContent = text.listFailed + ' ' + error.message;
    }
}

field('recover').addEventListener('click', async function() {
    await post('/recover', undefined, field('recovery-result'), text.rechecked, text.recheckFailed);
    await loadExams();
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
    await loadExams();
});

function ago(iso) {
    if (!iso) return text.never;
    const seconds = Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 1000));
    return fill(text.ago, { n: seconds });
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
            text.phases[row.phase] || row.phase || '-',
            row.pdfVersion ? row.pdfVersion.substring(0, 8) : '-',
            row.lockdownMode || '-',
            row.lastSeen ? (row.clockOffset >= 0 ? '+' : '') + row.clockOffset + ' s' : '-'
        ];
        cells.forEach(function(value, i) {
            add(tr, 'td', value, i === 1 || i === 5 ? 'num' : '');
        });
        const flags = add(tr, 'td', '');
        row.flags.forEach(function(name) {
            // A device never seen has no moment the problem began.
            const since = name === 'offline' && !row.lastSeen ? '' : clockTime(new Date(row.flagSince[name])) + ' · ';
            add(flags, 'div', since + (text.advice[name] || name), 'flag').title = name;
        });
        body.appendChild(tr);
    });
}

let answeredAt = null;

// The next poll waits for this one, so a slow console is not piled with requests.
async function poll() {
    const stale = field('stale');
    try {
        showRows(await get('/devices'));
        answeredAt = new Date();
        stale.hidden = true;
        field('devices').classList.remove('stale');
    } catch (error) {
        stale.textContent = answeredAt ? fill(text.stale, { time: clockTime(answeredAt) }) : text.neverAnswered;
        stale.hidden = false;
        field('devices').classList.add('stale');
    }
    updateExamButtons();
    setTimeout(poll, 2000);
}
loadExams();
poll();
