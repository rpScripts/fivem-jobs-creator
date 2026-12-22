'use strict';
// The menu: a list of jobs, the open job with its tabs, and the save bar. Drafts stay when the menu closes, so the
// admin can walk around in between. Nothing changes in the game before the server accepted a save.

const App = {
    drafts: [], // { job, stored (JSON of the server's version or null), revision, adopted, updatedBy, online }
    draft: null,
    tab: 'job',
    view: 'job', // 'job' | 'new' | 'setup'
    zone: 0, // position of the open zone, -1: choosing a type
    search: '',
    setup: { checks: [] },
    edition: 'lite',
    framework: '',
    status: '',
    busy: false,
    tabs: [], // { id, label, show(draft), render(draft) }; Pro adds some
    starters: [], // { render() }: ways to begin a new job; Pro adds some
    headerActions: [], // function(draft) → button
};

const root = document.getElementById('app');
const server = (name, ...args) => game('server', { name, args, count: args.length });
const copy = (value) => JSON.parse(JSON.stringify(value));
const isDirty = (draft) => draft.stored !== JSON.stringify(draft.job);
const listOf = (value) => (Array.isArray(value) ? value : []); // Lua sends {} for an empty list

// Lua cannot tell an empty list from an empty object: puts [] where the schema has a list.
function fromLua(job) {
    const fix = (spec, value) => {
        if (value === undefined || value === null) return value;
        if (spec.kind === 'set') return listOf(value);
        if (spec.kind === 'list') return listOf(value).map((entry) => fix(spec.of, entry));
        const fields = spec.kind === 'location' ? [...Schema.location, ...listOf(Schema.types[value.type])] : spec.fields;
        for (const field of fields ?? []) if (field.key in value) value[field.key] = fix(field, value[field.key]);
        return value;
    };
    return fix({ kind: 'object', fields: Schema.job }, copy(job));
}

// ── drafts ───────────────────────────────────────────────────────────────────────────────────────────────────

function applyEntry(draft, entry) {
    draft.job = fromLua(entry.job);
    draft.stored = JSON.stringify(draft.job);
    draft.latest = null;
    Object.assign(draft, { revision: entry.revision, adopted: entry.adopted, updatedBy: entry.updatedBy, online: entry.online });
}

function load(data) {
    Locale = data.locale;
    Schema = data.schema;
    Lists.items = Array.isArray(data.items) ? {} : data.items;
    Object.assign(App, { setup: data.setup, edition: data.edition, framework: data.framework });
    document.documentElement.lang = data.language ?? 'en';
    const before = App.drafts;
    App.drafts = listOf(data.jobs).map((entry) => {
        const old = before.find((draft) => draft.stored && draft.job.name === entry.job.name);
        if (old && isDirty(old)) {
            // Unsaved work stays; a newer version on the server shows up as a conflict when saving.
            if (old.revision !== entry.revision) old.latest = entry;
            return Object.assign(old, { online: entry.online });
        }
        const draft = old ?? {};
        applyEntry(draft, entry);
        return draft;
    });
    App.drafts.push(...before.filter((draft) => !draft.stored && !App.drafts.includes(draft)));
    if (!App.drafts.includes(App.draft)) App.draft = App.drafts[0] ?? null;
    if (App.view !== 'setup' && !before.length) App.view = App.draft ? 'job' : 'new';
    if (App.view === 'job' && !App.draft) App.view = 'new';
    App.status = '';
}

function open(draft, tab = 'job') {
    Object.assign(App, { draft, tab, view: 'job', zone: 0, status: '' });
    Form.error = null;
    render();
}

function uniqueName(base) {
    const taken = new Set(App.drafts.map((draft) => draft.job.name));
    let name = base;
    for (let i = 2; taken.has(name); i++) name = `${base.slice(0, 17)}_${i}`;
    return name;
}

// A job from a template, an import or a copy. One with the ID of an existing job asks what to do.
function addJob(value) {
    const job = fromLua(value);
    job.framework = App.framework;
    for (const location of job.locations) delete location.id;
    const same = App.drafts.find((draft) => draft.job.name === job.name);
    const asNew = (name) => {
        const draft = { job: { ...job, name }, stored: null };
        App.drafts.push(draft);
        open(draft);
        App.status = t('ui_check_positions');
        renderBar();
    };
    if (!same) return asNew(job.name);
    ask({
        title: t('ui_same_title', job.name),
        text: t('ui_same_text'),
        actions: [
            { label: t('ui_same_new'), run: () => asNew(uniqueName(job.name)) },
            { label: t('ui_same_replace'), run: () => { same.job = job; open(same); } },
        ],
    });
}

function newJob() {
    const job = {
        name: '', label: '', framework: App.framework, defaultDuty: true, offDutyPay: false,
        grades: [
            { name: 'employee', label: t('ui_first_grade'), salary: 100, isBoss: false },
            { name: 'boss', label: t('ui_last_grade'), salary: 200, isBoss: true },
        ],
        vehicles: [], locations: [],
    };
    freshName.add(job);
    const draft = { job, stored: null };
    App.drafts.push(draft);
    open(draft);
    document.getElementById(idOf('label')).focus();
}

function discard(draft) {
    if (draft.latest) applyEntry(draft, draft.latest);
    else if (draft.stored) draft.job = JSON.parse(draft.stored);
    else {
        App.drafts = App.drafts.filter((other) => other !== draft);
        App.draft = App.drafts[0] ?? null;
        App.view = App.draft ? 'job' : 'new';
    }
    App.zone = 0;
    App.status = '';
    Form.error = null;
    render();
}

// ── saving and removing ──────────────────────────────────────────────────────────────────────────────────────

async function busy(work) {
    if (App.busy) return;
    App.busy = true;
    renderBar();
    try {
        await work();
    } catch (error) {
        console.error(error);
        App.status = t('failed');
    }
    App.busy = false;
    render();
}

const save = (adopt = false) => busy(async () => {
    const draft = App.draft;
    if (!draft || !isDirty(draft)) return;
    const answer = await server('save', draft.job, draft.revision ?? null, adopt);
    Form.error = null;
    App.status = '';
    if (answer.saved) {
        applyEntry(draft, answer.saved);
        App.setup = answer.setup;
        App.status = t('ui_saved');
    } else if (answer.exists) {
        ask({
            title: t('ui_adopt_title', draft.job.name),
            text: t('ui_adopt_text'),
            actions: [{ label: t('ui_adopt'), run: () => save(true) }],
        });
    } else if (answer.denied || answer.starting) {
        App.status = t(answer.starting ? 'starting' : 'failed');
    } else {
        if (answer.conflict) {
            if (answer.current) draft.latest = answer.current;
            else Object.assign(draft, { stored: null, revision: undefined });
        }
        Form.error = { path: answer.path ?? '', message: answer.message };
        showError(answer.path ?? '');
    }
});

// Opens the tab and zone the problem is in.
function showError(path) {
    const [first, second] = path.split('.');
    const field = Schema.job.find((spec) => spec.key === first);
    if (!field) return;
    App.view = 'job';
    App.tab = first === 'locations' ? 'zones' : (field.tab ?? 'job');
    if (first === 'locations' && second) App.zone = Number(second) - 1;
    render();
    const target = document.querySelector(`[data-path="${path}"]`);
    target?.scrollIntoView({ block: 'center' });
    (target?.querySelector('input, button') ?? document.getElementById(idOf(path)))?.focus();
}

function remove(draft) {
    ask({
        title: t('ui_delete_title', draft.job.label),
        text: t(draft.adopted ? 'ui_delete_adopted' : 'ui_delete_text', draft.online ?? 0),
        actions: [{
            label: t('ui_delete'),
            danger: true,
            run: () => busy(async () => {
                const answer = await server('remove', JSON.parse(draft.stored).name, draft.revision);
                if (!answer.removed) return void (App.status = answer.message ?? t('failed'));
                App.setup = answer.setup;
                App.drafts = App.drafts.filter((other) => other !== draft);
                App.draft = App.drafts[0] ?? null;
                App.view = App.draft ? 'job' : 'new';
                App.status = t('ui_deleted');
            }),
        }],
    });
}

function tryJob(draft) {
    ask({
        title: t('ui_try_title'),
        text: t('ui_try_text'),
        actions: draft.job.grades.map((grade, index) => ({
            label: grade.label,
            run: () => busy(async () => {
                const answer = await server('join', draft.job.name, index);
                App.status = answer.joined ? t('ui_joined', draft.job.label, grade.label) : (answer.message ?? t('failed'));
            }),
        })),
    });
}

// ── questions ────────────────────────────────────────────────────────────────────────────────────────────────

function ask({ title, text, content, actions = [] }) {
    const dialog = h('dialog', { 'aria-labelledby': 'dialog-title' },
        h('h2', { id: 'dialog-title' }, title), text && h('p', {}, text), content,
        h('div', { class: 'dialog-buttons' },
            button(t(actions.length ? 'ui_cancel' : 'ui_close'), () => dialog.close()),
            actions.map((action) => button(action.label, () => { dialog.close(); action.run(); }, { class: `button ${action.danger ? 'danger' : 'primary'}` }))));
    dialog.addEventListener('close', () => dialog.remove());
    root.append(dialog);
    dialog.showModal();
}

function copyText(area, note) {
    area.select();
    document.execCommand('copy'); // the clipboard API is off inside the game
    note.textContent = t('ui_copied');
}

// ── drawing ──────────────────────────────────────────────────────────────────────────────────────────────────

const TABS = [
    { id: 'job', label: 'ui_tab_job', render: renderJob },
    { id: 'zones', label: 'ui_tab_zones', render: renderZones },
];

function sideBar() {
    const words = App.search.trim().toLowerCase();
    const list = h('ul', { class: 'jobs', id: 'job-names' }, App.drafts.filter((draft) => `${draft.job.label} ${draft.job.name}`.toLowerCase().includes(words)).map((draft) =>
        h('li', {}, h('button', { type: 'button', class: 'job', 'aria-current': App.view === 'job' && App.draft === draft && 'true', onclick: () => open(draft, App.tab) },
            h('span', { class: 'job-label' }, draft.job.label || t('ui_unnamed')),
            h('span', { class: 'hint' }, draft.job.name || '–'),
            isDirty(draft) && h('span', { class: 'dot', title: t('ui_unsaved'), role: 'img', 'aria-label': t('ui_unsaved') })))));
    const problems = listOf(App.setup.checks).filter((check) => !check.ok).length;
    const search = h('input', { type: 'text', id: 'job-search', value: App.search, placeholder: t('ui_search_jobs'), 'aria-label': t('ui_search_jobs'), autocomplete: 'off', spellcheck: 'false' });
    search.addEventListener('input', () => { App.search = search.value; render(); });
    return h('nav', { class: 'side', 'aria-label': t('ui_jobs') },
        h('div', { class: 'side-head' }, h('h1', {}, 'Jobs Creator'), button([icon('plus'), t('ui_new')], () => {
            if (!App.starters.length) return newJob();
            Object.assign(App, { view: 'new', status: '' });
            render();
        }, { class: 'button primary' })),
        App.drafts.length > 7 && search,
        list,
        h('button', { type: 'button', class: 'job setup', 'aria-current': App.view === 'setup' && 'true', onclick: () => { App.view = 'setup'; render(); } },
            h('span', { class: 'job-label' }, t('ui_setup')),
            h('span', { class: problems ? 'warn' : 'hint' }, problems ? t('ui_problems', problems) : t('ui_all_good'))));
}

function renderJob(draft) {
    const shown = Schema.job.filter((spec) => !spec.tab && !spec.hidden && spec.key !== 'locations');
    const order = ['label', 'name', 'type', 'interaction', 'defaultDuty', 'offDutyPay'];
    const general = order.map((key) => shown.find((spec) => spec.key === key)).filter(Boolean)
        // qb-target only exists for QBCore.
        .map((spec) => (spec.key === 'interaction' && App.framework !== 'qbcore' ? { ...spec, values: spec.values.filter((value) => value !== 'qb-target') } : spec));
    return [fieldsOf(general, draft.job), fieldsOf(shown.filter((spec) => !order.includes(spec.key)), draft.job)];
}

const TYPE_BLIPS = { duty: [487, 0], stash: [478, 0], garage: [357, 0], armory: [110, 1], shop: [52, 2], crafting: [566, 5], harvest: [501, 2], process: [499, 5], sell: [431, 2], boss: [525, 0], wardrobe: [73, 0], teleport: [50, 0] };
Form.start = (spec, owner) => {
    if (spec.key === 'blip') return { sprite: TYPE_BLIPS[owner.type][0], color: TYPE_BLIPS[owner.type][1] };
    if (spec.key === 'ped') return { model: 's_m_m_security_01' };
    if (spec.key === 'marker') return { type: 2, color: '#ffffff' };
    if (spec.key === 'dispatch') return { command: `call${owner.name}`.slice(0, 20), cooldown: 60, blipSeconds: 120 };
};

async function addZone(type) {
    const { job } = App.draft;
    const zone = { type, label: t(`ui_z_${type}`), coords: await game('position'), requiredGrade: type === 'boss' ? job.grades.length - 1 : 0, ...blankObject(listOf(Schema.types[type])) };
    if (type === 'harvest') zone.radius = 10;
    job.locations.push(zone);
    App.zone = job.locations.length - 1;
    render();
    document.getElementById(idOf(`locations.${job.locations.length}.label`)).focus();
}

function zoneTypes() {
    return h('div', { class: 'zone-types' },
        h('h3', { tabindex: -1, id: 'zone-types' }, t('ui_which_zone')), h('p', { class: 'help' }, t('ui_zone_here')),
        h('div', { class: 'tiles' }, Schema.order.map((type) => h('button', { type: 'button', class: 'tile', onclick: () => addZone(type) }, h('strong', {}, t(`ui_z_${type}`)), h('span', { class: 'help' }, t(`ui_zh_${type}`))))),
        App.edition === 'lite' && h('p', { class: 'help' }, t('ui_pro_hint')));
}

function zoneList(draft, max) {
    const { locations } = draft.job;
    return h('div', { class: 'zone-list' },
        h('ul', { id: 'zone-names' }, locations.map((entry, index) => h('li', {}, h('button', { type: 'button', class: 'job', 'aria-current': index === App.zone && 'true', onclick: () => { App.zone = index; render(); } },
            h('span', { class: 'job-label' }, entry.label || t('ui_unnamed')), h('span', { class: 'hint' }, t(`ui_z_${entry.type}`)))))),
        h('div', { class: 'buttons' }, button([icon('plus'), t('ui_add_zone')], () => { App.zone = -1; render(); document.getElementById('zone-types').focus(); }, { disabled: locations.length >= max }), h('span', { class: 'count' }, `${locations.length}/${max}`)));
}

function renderZones(draft) {
    const { locations } = draft.job;
    const zone = App.zone >= 0 ? locations[App.zone] : undefined;
    const max = Schema.job.find((spec) => spec.key === 'locations').max;
    const path = `locations.${App.zone + 1}`;
    const base = Object.fromEntries(Schema.location.map((spec) => [spec.key, spec]));
    const own = zone ? listOf(Schema.types[zone.type]) : [];
    const look = ['blip', 'ped', 'marker'].map((key) => base[key]);
    // A public zone has no grade.
    const main = [base.label, base.coords, ...own.filter((spec) => spec.key === 'access'), base.requiredGrade, ...own.filter((spec) => spec.key !== 'access')];
    return h('div', { class: 'zones' },
        zoneList(draft, max),
        h('div', { class: 'zone', id: 'zone-scroll' }, !zone ? zoneTypes() : [
            h('div', { class: 'card-head' }, h('h3', {}, t(`ui_z_${zone.type}`)),
                h('div', { class: 'buttons' },
                    button(t('ui_copy'), () => {
                        const twin = copy(zone);
                        delete twin.id;
                        locations.push(twin);
                        App.zone = locations.length - 1;
                        render();
                    }, { class: 'button quiet', disabled: locations.length >= max }),
                    button(t('ui_delete'), () => {
                        locations.splice(App.zone, 1);
                        App.zone = Math.max(0, App.zone - 1);
                        if (!locations.length) App.zone = -1;
                        Form.error = null;
                        render();
                    }, { class: 'button quiet' }))),
            Form.error?.path === path && h('p', { class: 'error' }, Form.error.message),
            fieldsOf(main, zone, path),
            h('h4', {}, t('ui_look')),
            fieldsOf([base.radius, ...look], zone, path),
        ]));
}

function renderSetup() {
    const { install } = App.setup;
    const note = h('span', { class: 'count', role: 'status' });
    const area = install && h('textarea', { readonly: true, rows: 8, 'aria-label': install.file }, install.text);
    return h('section', { class: 'page' }, h('h2', { tabindex: -1 }, t('ui_setup')),
        h('ul', { class: 'setup-list' }, listOf(App.setup.checks).map((check) => h('li', { class: check.ok ? '' : 'warn' }, h('span', { class: 'state' }, t(check.ok ? 'ui_ok' : 'ui_problem')), h('span', {}, check.text)))),
        install && [h('p', { class: 'help' }, t('ui_install', install.file)), area, h('div', { class: 'buttons' }, button(t('ui_copy_text'), () => copyText(area, note)), note)]);
}

function renderNew() {
    return h('section', { class: 'page' }, h('h2', { tabindex: -1 }, t('ui_new')),
        h('div', { class: 'card start' }, h('div', {}, h('strong', {}, t('ui_empty_job')), h('p', { class: 'help' }, t('ui_empty_help'))), button(t('ui_start_empty'), newJob, { class: 'button primary' })),
        App.starters.map((starter) => starter.render()));
}

function jobHead(draft) {
    const facts = [draft.job.name, draft.stored && t('ui_online', draft.online ?? 0), draft.updatedBy && t('ui_changed_by', draft.updatedBy)].filter(Boolean).join(' · ');
    return h('header', { class: 'job-head' },
        h('div', {}, h('h2', {}, draft.job.label || t('ui_unnamed')), h('p', { class: 'help' }, facts)),
        h('div', { class: 'buttons' },
            draft.stored && !isDirty(draft) && button(t('ui_try'), () => tryJob(draft)),
            App.headerActions.map((action) => action(draft)),
            draft.stored && button(t('ui_copy'), () => addJob({ ...draft.job, name: uniqueName(draft.job.name) }), { class: 'button quiet' }),
            draft.stored && button(t('ui_delete'), () => remove(draft), { class: 'button quiet' })));
}

function renderOpenJob(draft) {
    const tabs = [...TABS, ...App.tabs].filter((tab) => !tab.show || tab.show(draft));
    if (!tabs.some((tab) => tab.id === App.tab)) App.tab = 'job';
    const current = tabs.find((tab) => tab.id === App.tab);
    const select = (id) => { App.tab = id; render(); document.getElementById(`tab-${id}`).focus(); };
    return [
        jobHead(draft),
        h('div', { class: 'tabs', role: 'tablist' }, tabs.map((tab, index) => h('button', {
            type: 'button', role: 'tab', id: `tab-${tab.id}`, 'aria-selected': String(tab === current), 'aria-controls': 'panel', tabindex: tab === current ? 0 : -1, onclick: () => select(tab.id),
            onkeydown: (event) => {
                const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
                if (step) select(tabs[(index + step + tabs.length) % tabs.length].id);
            },
        }, t(tab.label)))),
        h('div', { class: `panel panel-${current.id}`, id: 'panel', role: 'tabpanel', 'aria-labelledby': `tab-${current.id}` }, current.render(draft)),
    ];
}

function saveBar() {
    const draft = App.view === 'job' ? App.draft : null;
    const dirty = draft && isDirty(draft);
    const text = Form.error?.message ?? (App.status || (dirty ? t(draft.stored ? 'ui_unsaved' : 'ui_not_saved_yet') : ''));
    return h('footer', { class: `bar${text || App.view === 'job' ? '' : ' empty'}`, id: 'bar' },
        h('p', { role: 'status', class: Form.error ? 'error' : '' }, text),
        h('div', { class: 'buttons' }, dirty && [
            button(t('ui_discard'), () => (draft.stored ? discard(draft) : ask({ title: t('ui_discard_title'), text: t('ui_discard_text'), actions: [{ label: t('ui_discard'), danger: true, run: () => discard(draft) }] })), { disabled: App.busy, id: 'discard' }),
            button(t(App.busy ? 'ui_saving' : 'ui_save'), () => save(), { class: 'button primary', disabled: App.busy, id: 'save' }),
        ]));
}
function renderBar() {
    document.getElementById('bar')?.replaceWith(saveBar());
}

const SCROLLERS = ['panel', 'zone-scroll', 'page-scroll', 'job-names', 'zone-names'];
let shown = '';
function render() {
    closePicker(false);
    const where = `${App.view} ${App.tab} ${App.zone} ${App.drafts.indexOf(App.draft)}`;
    const scroll = where === shown ? SCROLLERS.map((id) => document.getElementById(id)?.scrollTop ?? 0) : [];
    shown = where;
    const focused = document.activeElement?.id;
    const caret = document.activeElement?.selectionStart;
    Form.job = App.draft?.job ?? null;
    Form.saved = !!App.draft?.stored;
    const main = App.view === 'setup' ? renderSetup() : App.view === 'new' || !App.draft ? renderNew() : renderOpenJob(App.draft);
    const dialogs = [...root.querySelectorAll('dialog')];
    const frame = h('div', { class: 'window', role: 'region', 'aria-label': 'Jobs Creator' }, sideBar(),
        h('main', { class: App.view === 'job' ? '' : 'scroll', id: App.view === 'job' ? undefined : 'page-scroll' }, main), saveBar(),
        iconButton('close', t('ui_close'), close, { class: 'icon-button close' }));
    const old = root.querySelector('.window');
    if (old) old.replaceWith(frame);
    else root.prepend(frame);
    if (dialogs.length) return;
    SCROLLERS.forEach((id, index) => { if (scroll[index]) document.getElementById(id).scrollTop = scroll[index]; });
    if (focused) {
        const node = document.getElementById(focused);
        node?.focus({ preventScroll: true });
        if (typeof caret === 'number' && node?.setSelectionRange && node.type === 'text') node.setSelectionRange(caret, caret);
    }
}

Form.changed = () => {
    if (Form.error) {
        Form.error = null;
        document.querySelectorAll('.has-error').forEach((node) => node.classList.remove('has-error'));
        document.querySelectorAll('.window .error').forEach((node) => node.remove());
    }
    App.status = '';
    renderBar();
    // Names and the unsaved mark around the form; the form itself stays, someone is typing in it.
    if (App.view !== 'job') return;
    const swap = (selector, make) => {
        const old = root.querySelector(selector);
        if (!old) return;
        const list = old.querySelector('ul')?.scrollTop;
        const next = make();
        old.replaceWith(next);
        if (list) next.querySelector('ul').scrollTop = list;
    };
    swap('.side', sideBar);
    swap('.job-head', () => jobHead(App.draft));
    swap('.zone-list', () => zoneList(App.draft, Schema.job.find((spec) => spec.key === 'locations').max));
};
Form.redraw = () => render();

// ── opening and closing ──────────────────────────────────────────────────────────────────────────────────────

function close() {
    closePicker(false);
    root.querySelectorAll('dialog').forEach((dialog) => dialog.close());
    game('close');
}

document.addEventListener('keydown', (event) => {
    if (root.hidden || root.querySelector('dialog')) return;
    if (event.key === 'Escape') {
        event.preventDefault();
        close();
    } else if (event.key.toLowerCase() === 's' && (event.ctrlKey || event.metaKey)) {
        event.preventDefault();
        save();
    }
});

window.addEventListener('message', ({ data }) => {
    if (data.action === 'load') {
        load(data.data);
        render();
    } else if (data.action === 'show') root.hidden = false;
    else if (data.action === 'hide') root.hidden = true;
});

fetch('data.json').then((answer) => answer.json()).then((lists) => {
    Object.assign(Lists, lists);
    if (App.draft) render();
});
