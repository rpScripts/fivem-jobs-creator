'use strict';
// Form fields built from shared/schema.lua. Everything is written as text nodes, never as HTML: names and labels come
// from other people. The game shows no native popups (select, datalist, colour picker), so lists use picker() below.

let Locale = {};
let Schema = {};
let Lists = { items: {}, peds: [], vehicles: [], blips: [], blipColors: [], markers: [] };

function t(key, ...args) {
    let next = 0;
    return (Locale[key] ?? key).replace(/%s/g, () => args[next++] ?? '');
}

function h(tag, props = {}, ...children) {
    const node = document.createElement(tag);
    for (const [key, value] of Object.entries(props)) {
        if (value === undefined || value === null || value === false) continue;
        if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
        else if (key === 'value') node.value = value;
        else node.setAttribute(key, value === true ? '' : value);
    }
    node.append(...children.flat(Infinity).filter((child) => child !== null && child !== undefined && child !== false));
    return node;
}

const ICONS = {
    plus: 'M12 5v14M5 12h14',
    trash: 'M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3',
    up: 'M6 15l6-6 6 6',
    down: 'M6 9l6 6 6-6',
    close: 'M6 6l12 12M18 6L6 18',
};
function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    path.setAttribute('d', ICONS[name]);
    svg.append(path);
    return svg;
}

function button(text, onclick, props = {}) {
    return h('button', { type: 'button', class: 'button', onclick, ...props }, text);
}
function iconButton(name, label, onclick, props = {}) {
    return h('button', { type: 'button', class: 'icon-button', 'aria-label': label, title: label, onclick, ...props }, icon(name));
}

// ── the game ─────────────────────────────────────────────────────────────────────────────────────────────────

async function game(name, data = {}) {
    const answer = await fetch(`https://${GetParentResourceName()}/${name}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=UTF-8' },
        body: JSON.stringify(data),
    });
    return answer.json();
}

// ── what the fields work on (app.js sets it for the job on screen) ───────────────────────────────────────────

const Form = {
    job: null, // the draft
    saved: false, // the job exists already: its ID is fixed
    error: null, // { path, message } of the last save
    changed() {}, // a value changed
    redraw() {}, // rows or fields came or went
};

const idOf = (path) => `f-${path}`;
const slugOf = (text) => {
    const slug = text.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '').slice(0, 20).replace(/_+$/, '');
    return /^[a-z]/.test(slug) ? slug : '';
};
const freshName = new WeakSet(); // new grades and jobs whose ID still follows the label

// The text of a field: 'grades_name' before 'name', so the same key can have several meanings.
function fieldText(kind, key, path) {
    const parent = path.split('.').slice(0, -1).filter((part) => !/^\d+$/.test(part)).pop() ?? 'job';
    return Locale[`ui_${kind}_${parent}_${key}`] ?? Locale[`ui_${kind}_${key}`];
}
const labelOf = (spec, path, owner) => Locale[`ui_f_${owner?.type}_${spec.key}`] ?? fieldText('f', spec.key, path) ?? spec.key;

function write(owner, key, value) {
    if (value === undefined) delete owner[key];
    else owner[key] = value;
    Form.changed();
}

// ── picker: a searchable list ────────────────────────────────────────────────────────────────────────────────

let openPicker = null;
function closePicker(refocus) {
    if (!openPicker) return;
    const { popup, trigger } = openPicker;
    openPicker = null;
    popup.remove();
    trigger.setAttribute('aria-expanded', 'false');
    if (refocus) trigger.focus();
}
document.addEventListener('mousedown', (event) => {
    if (openPicker && !openPicker.popup.contains(event.target) && !openPicker.trigger.contains(event.target)) closePicker(false);
});

const SHOWN = 80; // entries drawn at once; searching finds the rest

// options(): [{ value, label, hint, color }]. free(text): turns typed text that is not in the list into a value.
function picker({ id, label, text, options, free, pick, describedby, className = 'picker', invalid }) {
    const trigger = h('button', { type: 'button', id, class: className, 'aria-haspopup': 'listbox', 'aria-expanded': 'false', 'aria-describedby': describedby, 'aria-invalid': invalid && 'true' }, text, icon('down'));
    trigger.addEventListener('click', () => {
        if (openPicker?.trigger === trigger) return closePicker(true);
        closePicker(false);
        const all = options();
        const listId = `${id}-list`;
        const list = h('ul', { role: 'listbox', id: listId, 'aria-label': label });
        const search = h('input', {
            type: 'text', role: 'combobox', 'aria-expanded': 'true', 'aria-controls': listId, 'aria-label': t('ui_search'), placeholder: t(free ? 'ui_search_or_type' : 'ui_search'), autocomplete: 'off', spellcheck: 'false',
        });
        let found = [];
        let active = 0;
        const choose = (option) => {
            closePicker(true);
            pick(option.value, option);
        };
        const mark = (index) => {
            active = Math.max(0, Math.min(index, found.length - 1));
            [...list.children].forEach((row, i) => row.setAttribute('aria-selected', String(i === active)));
            const row = list.children[active];
            if (row && found.length) {
                search.setAttribute('aria-activedescendant', row.id);
                row.scrollIntoView({ block: 'nearest' });
            } else search.removeAttribute('aria-activedescendant');
        };
        const draw = () => {
            const words = search.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
            found = all.filter((option) => words.every((word) => `${option.label} ${option.hint ?? ''} ${option.value}`.toLowerCase().includes(word))).slice(0, SHOWN);
            const typed = free && search.value.trim() ? free(search.value) : undefined;
            if (typed !== undefined && !found.some((option) => option.value === typed)) found.push({ value: typed, label: t('ui_use', String(typed)), typed: true });
            list.replaceChildren(
                ...found.map((option, index) =>
                    h('li', { role: 'option', id: `${listId}-${index}`, onclick: () => choose(option), onmousemove: () => active !== index && mark(index) },
                        option.color && h('span', { class: 'swatch', style: `background:${option.color}` }), h('span', {}, option.label), option.hint && h('span', { class: 'hint' }, option.hint)),
                ),
            );
            if (!found.length) list.append(h('li', { class: 'empty' }, t('ui_nothing_found')));
            mark(0);
        };
        search.addEventListener('input', draw);
        search.addEventListener('keydown', (event) => {
            if (event.key === 'ArrowDown') mark(active + 1);
            else if (event.key === 'ArrowUp') mark(active - 1);
            else if (event.key === 'Enter' && found[active]) choose(found[active]);
            else if (event.key === 'Escape') closePicker(true);
            else if (event.key === 'Tab') return closePicker(false);
            else return;
            event.preventDefault();
            event.stopPropagation();
        });
        const popup = h('div', { class: 'popup' }, search, list);
        document.getElementById('app').append(popup);
        const box = trigger.getBoundingClientRect();
        draw();
        const below = innerHeight - box.bottom;
        popup.style.minWidth = `${box.width}px`;
        popup.style.left = `${Math.min(box.left, innerWidth - popup.offsetWidth - 8)}px`;
        if (below < popup.offsetHeight + 8 && box.top > below) popup.style.bottom = `${innerHeight - box.top + 4}px`;
        else popup.style.top = `${box.bottom + 4}px`;
        trigger.setAttribute('aria-expanded', 'true');
        openPicker = { popup, trigger };
        search.focus();
    });
    return trigger;
}

// ── values that come from a list ─────────────────────────────────────────────────────────────────────────────

const numbered = (names, first = 0) => names.map((name, value) => ({ value, label: name, hint: String(value) })).slice(first);
const gradeOptions = () => Form.job.grades.map((grade, value) => ({ value, label: grade.label || grade.name || '–', hint: String(value) }));
const WIDGETS = {
    item: { options: () => Object.entries(Lists.items).map(([value, label]) => ({ value: value.toLowerCase(), label, hint: value })), free: slugText },
    vehicle: { options: () => Lists.vehicles.map(([value, label]) => ({ value, label, hint: value })), free: slugText, check: true },
    ped: { options: () => Lists.peds.map((value) => ({ value, label: value })), free: slugText, check: true },
    grade: { options: gradeOptions },
    blip: { options: () => numbered(Lists.blips, 1).filter((option) => option.value <= 900), free: numberText },
    blipColor: { options: () => Lists.blipColors.map(([label, color], value) => ({ value, label, color, hint: String(value) })) },
    marker: { options: () => numbered(Lists.markers) },
    clothing: { options: () => Array.from({ length: 12 }, (_, value) => ({ value, label: t(`ui_clothing_${value}`), hint: String(value) })) },
};
function slugText(text) {
    return text.trim().toLowerCase().replace(/\s+/g, '_') || undefined;
}
function numberText(text) {
    return /^\d{1,3}$/.test(text.trim()) ? Number(text) : undefined;
}

// Asks the game whether it knows the model; a note, not an error, because add-on models may start later.
async function checkModel(model, note) {
    if (!model) return;
    const { missing } = await game('models', [model]);
    note.textContent = missing?.length ? t('ui_unknown_model', model) : '';
}

// ── one field ────────────────────────────────────────────────────────────────────────────────────────────────

function wrap(spec, path, control, { group, note, wide, owner } = {}) {
    const id = idOf(path);
    const error = Form.error?.path === path ? Form.error.message : null;
    const help = fieldText('h', spec.key, path);
    return h('div', { class: `field${wide ? ' wide' : ''}${error ? ' has-error' : ''}`, 'data-path': path, role: group && 'group', 'aria-labelledby': group && `${id}-label` },
        h(group ? 'span' : 'label', { class: 'label', id: `${id}-label`, for: group ? undefined : id }, labelOf(spec, path, owner)),
        control,
        help && h('p', { class: 'help', id: `${id}-help` }, help),
        note,
        error && h('p', { class: 'error', id: `${id}-error` }, error));
}
// aria attributes that connect a control with its help and error.
function describe(spec, path) {
    const invalid = Form.error?.path === path;
    const ids = [fieldText('h', spec.key, path) && `${idOf(path)}-help`, invalid && `${idOf(path)}-error`].filter(Boolean).join(' ');
    return { 'aria-describedby': ids || undefined, 'aria-invalid': invalid && 'true' };
}

function textInput(spec, owner, path) {
    const input = h('input', { type: 'text', id: idOf(path), value: owner[spec.key] ?? '', maxlength: spec.max, autocomplete: 'off', spellcheck: 'false', disabled: path === 'name' && Form.saved, ...describe(spec, path) });
    input.addEventListener('input', () => {
        if (spec.kind === 'slug') {
            const at = input.selectionStart;
            input.value = input.value.toLowerCase().replace(/[^a-z0-9_]/g, '_');
            input.setSelectionRange(at, at);
            freshName.delete(owner);
        }
        write(owner, spec.key, input.value);
        if (spec.key === 'label' && freshName.has(owner)) {
            owner.name = slugOf(input.value);
            const name = document.getElementById(idOf(path.replace(/label$/, 'name')));
            if (name) name.value = owner.name;
        }
    });
    return input;
}

function numberInput(spec, owner, path) {
    const input = h('input', { type: 'number', id: idOf(path), value: owner[spec.key] ?? '', min: spec.min, max: spec.max, step: spec.kind === 'int' ? 1 : 0.5, ...describe(spec, path) });
    input.addEventListener('input', () => write(owner, spec.key, input.value === '' ? undefined : Number(input.value)));
    return input;
}

function widgetInput(spec, owner, path, note) {
    const widget = WIDGETS[spec.widget];
    const value = owner[spec.key];
    const current = value === undefined || value === '' ? null : widget.options().find((option) => option.value === value);
    const shown = value === undefined || value === '' ? t('ui_choose') : (current?.label ?? String(value));
    if (widget.check && note) checkModel(value, note);
    return picker({
        id: idOf(path),
        label: labelOf(spec, path),
        text: [current?.color && h('span', { class: 'swatch', style: `background:${current.color}` }), h('span', { class: value === undefined || value === '' ? 'placeholder' : '' }, shown)],
        options: widget.options,
        free: widget.free,
        describedby: describe(spec, path)['aria-describedby'],
        invalid: Form.error?.path === path,
        pick(next, option) {
            // A known item or vehicle brings its name along.
            if ('label' in owner && !owner.label && !option.typed) owner.label = option.label;
            if (spec.key === 'item' && !owner.itemLabel && !option.typed) owner.itemLabel = option.label;
            write(owner, spec.key, next);
            Form.redraw();
        },
    });
}

function switchInput(id, checked, label, onchange, props = {}) {
    const node = h('button', { type: 'button', role: 'switch', id, class: 'switch', 'aria-checked': String(checked), 'aria-label': label, ...props }, h('span', {}));
    node.addEventListener('click', () => {
        const next = node.getAttribute('aria-checked') !== 'true';
        node.setAttribute('aria-checked', String(next));
        onchange(next);
    });
    return node;
}

// One of a few values, with arrow keys like radio buttons.
function choiceInput(spec, owner, path) {
    const value = owner[spec.key] ?? spec.values[0];
    const group = h('div', { class: 'segments', role: 'radiogroup', id: idOf(path), 'aria-labelledby': `${idOf(path)}-label` });
    const select = (next) => {
        write(owner, spec.key, next);
        [...group.children].forEach((node, index) => {
            const on = spec.values[index] === next;
            node.setAttribute('aria-checked', String(on));
            node.tabIndex = on ? 0 : -1;
            if (on) node.focus();
        });
    };
    spec.values.forEach((entry, index) => {
        const on = entry === value;
        group.append(h('button', {
            type: 'button', role: 'radio', 'aria-checked': String(on), tabindex: on ? 0 : -1, onclick: () => select(entry),
            onkeydown: (event) => {
                const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
                if (!step) return;
                event.preventDefault();
                select(spec.values[(index + step + spec.values.length) % spec.values.length]);
            },
        }, fieldText('v', entry, path) ?? entry));
    });
    return group;
}

function setInput(spec, owner, path) {
    return h('div', { class: 'checks' }, spec.values.map((value) => {
        const box = h('input', { type: 'checkbox', id: `${idOf(path)}-${value}` });
        box.checked = (owner[spec.key] ?? []).includes(value);
        box.addEventListener('change', () => {
            const chosen = spec.values.filter((entry) => (entry === value ? box.checked : (owner[spec.key] ?? []).includes(entry)));
            write(owner, spec.key, chosen.length ? chosen : undefined);
        });
        return h('label', { class: 'check' }, box, h('span', {}, t(`action_${value}`)));
    }));
}

const COLORS = ['#ffffff', '#e5484d', '#f5a524', '#f7ce46', '#46a758', '#12a594', '#3b82f6', '#8e8e8e'];
function colorInput(spec, owner, path) {
    const swatch = h('span', { class: 'swatch large', style: `background:${owner[spec.key]}` });
    const input = h('input', { type: 'text', id: idOf(path), value: owner[spec.key] ?? '', maxlength: 7, ...describe(spec, path) });
    const set = (value) => {
        input.value = value;
        swatch.style.background = value;
        write(owner, spec.key, value);
    };
    input.addEventListener('input', () => set(input.value.toLowerCase()));
    return h('div', { class: 'color' }, swatch, input, COLORS.map((color) => h('button', { type: 'button', class: 'swatch-button', 'aria-label': color, title: color, style: `background:${color}`, onclick: () => set(color) })));
}

const AXES = ['x', 'y', 'z', 'heading'];
function coordsInput(spec, owner, path) {
    const value = owner[spec.key];
    const label = labelOf(spec, path);
    const set = (coords) => {
        if (!coords || coords.x === undefined) return;
        write(owner, spec.key, coords);
        Form.redraw();
    };
    const aim = async () => {
        const kind = spec.key === 'spawn' ? 'vehicle' : spec.key === 'coords' && owner.ped ? 'ped' : 'zone';
        const model = kind === 'vehicle' ? Form.job.vehicles[0]?.model : kind === 'ped' ? owner.ped.model : undefined;
        const { coords } = await game('place', { kind, model, marker: owner.marker, heading: value?.heading });
        set(coords);
    };
    return h('div', { class: 'coords' },
        h('div', { class: 'buttons' },
            button(t('ui_here'), async () => set(await game('position')), { 'aria-label': `${label}: ${t('ui_here')}`, id: idOf(path) }),
            button(t('ui_aim'), aim, { 'aria-label': `${label}: ${t('ui_aim')}` }),
            value && button(t('ui_goto'), () => game('goto', value), { 'aria-label': `${label}: ${t('ui_goto')}`, class: 'button quiet' })),
        value
            ? h('div', { class: 'axes' }, AXES.map((axis) => {
                const [min, max] = Schema.coords[axis];
                const input = h('input', { type: 'number', step: 'any', min, max, value: value[axis] ?? '', 'aria-label': `${label}: ${axis === 'heading' ? t('ui_heading') : axis.toUpperCase()}` });
                input.addEventListener('input', () => write(value, axis, input.value === '' ? undefined : Number(input.value)));
                return h('label', {}, h('span', {}, axis === 'heading' ? '°' : axis.toUpperCase()), input);
            }))
            : h('p', { class: 'help' }, t('ui_not_placed')));
}

// ── objects and lists ────────────────────────────────────────────────────────────────────────────────────────

const START = { amount: 1, price: 10, salary: 100, duration: 5, cooldown: 60, slots: 50, maxWeight: 100000, min: 1, max: 3, maxAmount: 5000, blipSeconds: 60, component: 11 };

// An empty value for a field, ready to be filled in.
function blank(spec) {
    switch (spec.kind) {
        case 'text': case 'slug': return '';
        case 'int': case 'number': return START[spec.key] ?? spec.min;
        case 'bool': return false;
        case 'choice': return spec.values[0];
        case 'color': return '#ffffff';
        case 'coords': return undefined;
        case 'set': return [];
        case 'list': return spec.min > 0 ? [blank(spec.of)] : [];
        case 'object': return blankObject(spec.fields);
    }
}
function blankObject(fields) {
    const value = {};
    for (const field of fields) if (!field.optional && blank(field) !== undefined) value[field.key] = blank(field);
    return value;
}

const isFlat = (spec) => spec.kind === 'object' && spec.fields.every((field) => !['list', 'object', 'coords', 'set'].includes(field.kind));

// Grade numbers in zones, outfits and invoices follow their grade when the list changes.
function moveGradeNumbers(moved) {
    const visit = (value) => {
        if (!value || typeof value !== 'object') return;
        if (typeof value.requiredGrade === 'number') value.requiredGrade = moved(value.requiredGrade);
        Object.values(value).forEach(visit);
    };
    visit(Form.job);
}

function rowButtons(spec, list, index) {
    const swap = (to) => {
        [list[index], list[to]] = [list[to], list[index]];
        if (spec.key === 'grades') moveGradeNumbers((grade) => (grade === index ? to : grade === to ? index : grade));
        Form.changed();
        Form.redraw();
    };
    const remove = () => {
        list.splice(index, 1);
        if (spec.key === 'grades') moveGradeNumbers((grade) => Math.max(0, grade >= index ? grade - 1 : grade));
        Form.changed();
        Form.redraw();
    };
    return h('div', { class: 'row-buttons' },
        spec.key === 'grades' && [
            iconButton('up', t('ui_move_up', index + 1), () => swap(index - 1), { disabled: index === 0 }),
            iconButton('down', t('ui_move_down', index + 1), () => swap(index + 1), { disabled: index === list.length - 1 }),
        ],
        iconButton('trash', t('ui_remove', index + 1), remove, { disabled: list.length <= spec.min }));
}

function listInput(spec, owner, path) {
    const list = owner[spec.key] ?? [];
    const add = () => {
        const entry = blank(spec.of);
        if (spec.key === 'grades') freshName.add(entry);
        if (spec.key === 'grades') entry.salary = list[list.length - 1]?.salary ?? START.salary;
        write(owner, spec.key, [...list, entry]);
        Form.redraw();
        document.querySelector(`[data-path="${path}.${list.length + 1}"] :is(input, .picker)`)?.focus();
    };
    const nameOf = (entry, index) => entry.label || entry.name || entry.model || String(index + 1);
    const flat = isFlat(spec.of);
    // The label first where the ID is made from it (grades); items and vehicles are picked by their ID.
    const columns = spec.key === 'grades' ? [...spec.of.fields].sort((a, b) => (b.key === 'label') - (a.key === 'label')) : spec.of.fields;
    const rows = list.map((entry, index) => {
        const at = `${path}.${index + 1}`;
        const buttons = rowButtons(spec, list, index);
        if (!flat) {
            return h('div', { class: 'card', 'data-path': at },
                h('div', { class: 'card-head' }, h('strong', {}, nameOf(entry, index)), buttons),
                Form.error?.path === at && h('p', { class: 'error' }, Form.error.message),
                fieldsOf(spec.of.fields, entry, at));
        }
        return h('div', { class: 'row', 'data-path': at },
            columns.map((field) => {
                const fieldPath = `${at}.${field.key}`;
                const error = Form.error?.path === fieldPath && Form.error.message;
                const note = h('p', { class: 'note', role: 'status' });
                const control = field.kind === 'bool'
                    ? switchInput(idOf(fieldPath), entry[field.key], `${labelOf(field, fieldPath)} ${index + 1}`, (on) => write(entry, field.key, on))
                    : field.widget ? widgetInput(field, entry, fieldPath, note) : field.kind === 'int' ? numberInput(field, entry, fieldPath) : textInput(field, entry, fieldPath);
                if (field.kind !== 'bool') control.setAttribute('aria-label', `${labelOf(field, fieldPath)} ${index + 1}`);
                return h('div', { class: `cell ${field.kind}${error ? ' has-error' : ''}`, 'data-path': fieldPath }, control, field.widget && note, error && h('p', { class: 'error', id: `${idOf(fieldPath)}-error` }, error));
            }),
            buttons);
    });
    return h('div', { class: 'list' },
        flat && list.length > 0 && h('div', { class: 'row head', 'aria-hidden': 'true' }, columns.map((field) => h('span', { class: `cell ${field.kind}` }, labelOf(field, `${path}.1.${field.key}`))), h('span', { class: `row-buttons${spec.key === 'grades' ? ' three' : ''}` })),
        rows,
        h('div', { class: 'buttons' },
            button([icon('plus'), fieldText('add', spec.key, path) ?? t('ui_add')], add, { disabled: list.length >= spec.max }),
            h('span', { class: 'count' }, `${list.length}/${spec.max}`)));
}

// An optional part: a switch, and its fields while it is on.
function partInput(spec, owner, path) {
    const on = owner[spec.key] !== undefined;
    const help = fieldText('h', spec.key, path);
    return h('div', { class: `part${on ? ' on' : ''}`, 'data-path': path },
        h('div', { class: 'part-head' },
            h('div', {}, h('span', { class: 'label', id: `${idOf(path)}-label` }, labelOf(spec, path)), help && h('p', { class: 'help' }, help)),
            switchInput(idOf(path), on, labelOf(spec, path), (next) => {
                write(owner, spec.key, next ? (Form.start?.(spec, owner) ?? blankObject(spec.fields)) : undefined);
                Form.redraw();
            })),
        Form.error?.path === path && h('p', { class: 'error' }, Form.error.message),
        on && fieldsOf(spec.fields, owner[spec.key], path));
}

// The clothes of an outfit: taken from what the admin wears, single parts can be changed.
function clothesInput(spec, owner, path) {
    const note = h('p', { class: 'note', role: 'status' });
    const take = async () => {
        const { clothes, body, message } = await game('clothes');
        if (message) return void (note.textContent = message);
        if (body !== spec.key) return void (note.textContent = t(body === 'male' ? 'ui_wrong_body_male' : 'ui_wrong_body_female'));
        // Without face and hair: they belong to the person, not to the uniform.
        write(owner, spec.key, clothes.filter((part) => part.component !== 0 && part.component !== 2));
        Form.redraw();
    };
    return h('div', {},
        h('div', { class: 'buttons' }, button(t('ui_take_clothes'), take, { 'aria-label': `${labelOf(spec, path)}: ${t('ui_take_clothes')}` }), h('span', { class: 'count' }, t('ui_parts', owner[spec.key].length))),
        note,
        h('details', { open: Form.error?.path.startsWith(`${path}.`) }, h('summary', {}, t('ui_edit_parts')), listInput(spec, owner, path)));
}

function fieldOf(spec, owner, path) {
    const at = path ? `${path}.${spec.key}` : spec.key;
    const note = h('p', { class: 'note', role: 'status' });
    if (spec.widget) return wrap(spec, at, widgetInput(spec, owner, at, note), { note });
    switch (spec.kind) {
        case 'int': case 'number': return wrap(spec, at, numberInput(spec, owner, at));
        case 'bool': {
            const field = wrap(spec, at, switchInput(idOf(at), owner[spec.key] === true, labelOf(spec, at), (on) => write(owner, spec.key, on)));
            field.classList.add('inline');
            return field;
        }
        case 'choice': return wrap(spec, at, choiceInput(spec, owner, at), { group: true, owner });
        case 'set': return wrap(spec, at, setInput(spec, owner, at), { group: true, wide: true });
        case 'color': return wrap(spec, at, colorInput(spec, owner, at), { wide: true });
        case 'coords': return wrap(spec, at, coordsInput(spec, owner, at), { group: true, wide: true });
        case 'list': return wrap(spec, at, spec.key === 'male' || spec.key === 'female' ? clothesInput(spec, owner, at) : listInput(spec, owner, at), { group: true, wide: true });
        case 'object': return spec.optional ? partInput(spec, owner, at) : wrap(spec, at, fieldsOf(spec.fields, owner[spec.key], at), { group: true, wide: true });
        default: return wrap(spec, at, textInput(spec, owner, at));
    }
}

function fieldsOf(specs, owner, path = '') {
    return h('div', { class: 'fields' }, specs.filter((spec) => !spec.hidden).map((spec) => fieldOf(spec, owner, path)));
}
