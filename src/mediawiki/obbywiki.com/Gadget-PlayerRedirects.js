/**
 * Gadget-PlayerRedirects
 *
 * Adds a "Manage redirects" dialog on player pages using the past username history fetched by Module:PlayerInfobox and exposed via .ow-player-redirects-meta.
 */
'use strict';

const REDIRECT_CATEGORY = '[[Category:Player username redirects]]';
const BATCH_SIZE = 50;
const MAX_LINKSHERE_CONTINUES = 2;

function normalize_title(title) {
	return title ? String(title).replace(/_/g, ' ').trim() : '';
}

function parse_redirect_target(wikitext) {
	if (typeof wikitext !== 'string') { return null; }

	const match = wikitext.match(/^\s*#redirect\s*\[\[\s*:?\s*([^\]|#]+)/i);

	return match ? normalize_title(match[1]) : null;
}

function chunk_array(arr, size) {
	const chunks = [];

	for (let i = 0; i < arr.length; i += size) {
		chunks.push(arr.slice(i, i + size));
	}

	return chunks;
}

function create_el(tag, class_name, text) {
	const el = document.createElement(tag);

	if (class_name) {
		el.className = class_name;
	}

	if (text !== undefined && text !== null) {
		el.textContent = text;
	}

	return el;
}

function mw_api_call(deferred) {
	return new Promise((resolve, reject) => {
		deferred.then(resolve, (code, data) => {
			const message = (data && data.error && data.error.info) || String(code || 'Request failed');
			const err = new Error(message);

			err.code = code;
			reject(err);
		});
	});
}

function parse_past_usernames(raw) {
	if (!raw) { return []; }

	try {
		const parsed = JSON.parse(raw);
		if (!Array.isArray(parsed)) { return []; }

		const seen = new Set();
		const out = [];

		for (const entry of parsed) {
			const name = String(entry || '').replace(/^[@~]+/, '').trim();

			if (!name) { continue; }

			const key = name.toLowerCase();
			if (seen.has(key)) { continue; }

			seen.add(key);
			out.push(name);
		}

		return out;
	} catch (err) {
		void err;
		return [];
	}
}

async function query_chunk(api, titles) {
	const pages_by_title = new Map();
	const normalized_map = new Map();

	const merge_response = (res) => {
		const query = res && res.query;

		if (!query) { return; }

		for (const norm of query.normalized || []) {
			normalized_map.set(norm.from, norm.to);
		}

		for (const page of query.pages || []) {
			let existing = pages_by_title.get(page.title);

			if (!existing) {
				existing = {
					title: page.title,
					missing: Boolean(page.missing),
					redirect: Boolean(page.redirect),
					revisions: page.revisions || [],
					links_here_ids: new Set(),
				};
				pages_by_title.set(page.title, existing);
			} else if (page.revisions && page.revisions.length && !existing.revisions.length) {
				existing.revisions = page.revisions;
			}

			for (const lh of page.linkshere || []) {
				if (lh && lh.pageid !== undefined) {
					existing.links_here_ids.add(lh.pageid);
				}
			}
		}
	};

	let continue_params = null;
	for (let depth = 0; depth <= MAX_LINKSHERE_CONTINUES; depth++) {
		const params = Object.assign({
			action: 'query',
			formatversion: 2,
			titles: titles.join('|'),
			prop: 'info|revisions|linkshere',
			rvprop: 'content|timestamp',
			rvslots: 'main',
			lhnamespace: 0,
			lhprop: 'pageid',
			lhlimit: 'max',
		}, continue_params || {});
		const res = await mw_api_call(api.get(params));

		merge_response(res);

		if (!(res && res.continue && res.continue.lhcontinue)) { break; }

		continue_params = {
			continue: res.continue.continue,
			lhcontinue: res.continue.lhcontinue,
		};
	}

	return { pages_by_title, normalized_map };
}

async function inspect_past_usernames(api, canonical_title, usernames) {
	const canonical_norm = normalize_title(canonical_title);
	const all_pages = new Map();
	const all_normalized = new Map();

	for (const chunk of chunk_array(usernames, BATCH_SIZE)) {
		const titles = chunk.map((name) => `@${name}`);
		const { pages_by_title, normalized_map } = await query_chunk(api, titles);

		for (const [k, v] of pages_by_title) {
			all_pages.set(k, v);
		}

		for (const [k, v] of normalized_map) {
			all_normalized.set(k, v);
		}
	}

	return usernames.map((username) => {
		const raw_title = `@${username}`;
		const resolved_title = all_normalized.get(raw_title) || raw_title;
		const page = all_pages.get(resolved_title);

		if (!page || page.missing) {
			const missing_links = page ? page.links_here_ids.size : 0;

			return {
				username,
				title: resolved_title,
				status: 'missing',
				links_here_count: missing_links,
				current_target: null,
				timestamp: null,
				selected: missing_links > 0,
				result_state: null,
				result_message: null,
			};
		}

		const links_here_count = page.links_here_ids.size;

		if (page.redirect) {
			const rev = page.revisions && page.revisions[0];
			const content = (rev && rev.slots && rev.slots.main && rev.slots.main.content) || '';
			const target = parse_redirect_target(content);
			const is_synced = target !== null && target === canonical_norm;

			return {
				username,
				title: resolved_title,
				status: is_synced ? 'synced' : 'stale',
				links_here_count,
				current_target: target,
				timestamp: (rev && rev.timestamp) || null,
				selected: !is_synced,
				result_state: null,
				result_message: null,
			};
		}

		return {
			username,
			title: resolved_title,
			status: 'conflict',
			links_here_count,
			current_target: null,
			timestamp: null,
			selected: false,
			result_state: null,
			result_message: null,
		};
	});
}

function is_actionable(item) {
	return item.status === 'missing' || item.status === 'stale';
}

function open_redirect_dialog(config) {
	const existing_dialog = document.getElementById('ow-player-redirects-dialog');
	if (existing_dialog) {
		existing_dialog.remove();
	}

	const api = new mw.Api();
	const state = {
		loading: true,
		applying: false,
		filter: '',
		items: [],
		error: null,
		summary_text: '',
	};

	const dialog = create_el('dialog', 'ow-pr-dialog');
	dialog.id = 'ow-player-redirects-dialog';
	dialog.setAttribute('aria-labelledby', 'ow-pr-dialog-title');

	const header = create_el('div', 'ow-pr-header');
	const title_wrap = create_el('div', 'ow-pr-title-wrap');
	const heading = create_el('h2', 'ow-pr-title', 'Manage past username redirects');
	heading.id = 'ow-pr-dialog-title';

	const subtitle = create_el('div', 'ow-pr-subtitle', `Target article: ${config.canonical_title}`);
	title_wrap.append(heading, subtitle);

	const close_btn = create_el('button', 'ow-pr-close', '×');
	close_btn.type = 'button';
	close_btn.setAttribute('aria-label', 'Close');
	header.append(title_wrap, close_btn);

	const intro = create_el(
		'p',
		'ow-pr-intro',
		'Select only relevant past usernames to redirect here. Missing names with existing mainspace links and stale redirects were selected automatically.'
	);

	const toolbar = create_el('div', 'ow-pr-toolbar');
	const filter_input = create_el('input', 'ow-pr-filter');
	filter_input.type = 'search';
	filter_input.placeholder = 'Filter past usernames...';
	filter_input.setAttribute('aria-label', 'Filter past usernames');

	const quick_actions = create_el('div', 'ow-pr-quick-actions');
	const select_linked_btn = create_el('button', 'ow-pr-link-btn', 'Select linked');
	select_linked_btn.type = 'button';

	const select_all_btn = create_el('button', 'ow-pr-link-btn', 'Select all');
	select_all_btn.type = 'button';

	const clear_btn = create_el('button', 'ow-pr-link-btn', 'Clear');
	clear_btn.type = 'button';

	const refresh_btn = create_el('button', 'ow-pr-link-btn', 'Refresh');
	refresh_btn.type = 'button';

	quick_actions.append(select_linked_btn, select_all_btn, clear_btn, refresh_btn);
	toolbar.append(filter_input, quick_actions);

	const body = create_el('div', 'ow-pr-body');
	const status_bar = create_el('div', 'ow-pr-status-bar');
	status_bar.setAttribute('aria-live', 'polite');

	const footer = create_el('div', 'ow-pr-footer');
	const selection_count = create_el('span', 'ow-pr-selection-count');
	const footer_buttons = create_el('div', 'ow-pr-footer-buttons');
	const cancel_btn = create_el('button', 'ow-pr-btn ow-pr-btn--secondary', 'Close');
	cancel_btn.type = 'button';

	const apply_btn = create_el('button', 'ow-pr-btn ow-pr-btn--primary', 'Apply selected');
	apply_btn.type = 'button';

	footer_buttons.append(cancel_btn, apply_btn);
	footer.append(selection_count, footer_buttons);

	dialog.append(header, intro, toolbar, body, status_bar, footer);
	document.body.appendChild(dialog);

	const close_modal = () => {
		if (state.applying) { return; }
		if (dialog.open) { dialog.close(); }

		dialog.remove();
	};

	const get_selected_items = () => state.items.filter((item) => is_actionable(item) && item.selected);

	const render_badge = (item) => {
		if (item.result_state === 'working') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--working', 'Saving...');
		}
		if (item.result_state === 'created') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--ok', 'Created');
		}
		if (item.result_state === 'updated') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--ok', 'Updated');
		}
		if (item.result_state === 'error') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--error', item.result_message || 'Failed');
		}

		if (item.status === 'synced') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--ok', 'Redirects here');
		}
		if (item.status === 'stale') {
			const target_label = item.current_target ? `Redirects to ${item.current_target}` : 'Stale redirect';
			return create_el('span', 'ow-pr-badge ow-pr-badge--warn', target_label);
		}
		if (item.status === 'conflict') {
			return create_el('span', 'ow-pr-badge ow-pr-badge--error', 'Article exists (skipped)');
		}
		if (item.links_here_count > 0) {
			const suffix = item.links_here_count === 1 ? ' page' : ' pages';
			return create_el('span', 'ow-pr-badge ow-pr-badge--linked', `Linked on ${item.links_here_count}${suffix}`);
		}
		return create_el('span', 'ow-pr-badge ow-pr-badge--muted', 'Not created');
	};

	const update_footer = () => {
		const selected = get_selected_items();
		const create_count = selected.filter((i) => i.status === 'missing').length;
		const update_count = selected.filter((i) => i.status === 'stale').length;
		const total = selected.length;

		if (total === 0) {
			selection_count.textContent = '0 selected';
			apply_btn.textContent = 'Apply selected';
			apply_btn.disabled = true;

			return;
		}

		const parts = [];

		if (create_count > 0) {
			parts.push(`create ${create_count}`);
		}

		if (update_count > 0) {
			parts.push(`update ${update_count}`);
		}

		selection_count.textContent = `${total} selected (${parts.join(', ')})`;
		apply_btn.textContent = state.applying ? 'Applying...' : `Apply (${total})`;
		apply_btn.disabled = state.applying || state.loading;
	};

	const render = () => {
		body.innerHTML = '';

		const controls_disabled = state.loading || state.applying;
		select_linked_btn.disabled = controls_disabled;
		select_all_btn.disabled = controls_disabled;
		clear_btn.disabled = controls_disabled;
		refresh_btn.disabled = controls_disabled;
		close_btn.disabled = state.applying;
		cancel_btn.disabled = state.applying;

		if (state.loading) {
			body.appendChild(create_el('div', 'ow-pr-empty', `Checking redirect status for ${config.past_usernames.length} past username(s)...`));
			selection_count.textContent = '';
			apply_btn.disabled = true;
			apply_btn.textContent = 'Apply selected';
			status_bar.textContent = state.summary_text;

			return;
		}

		if (state.error) {
			body.appendChild(create_el('div', 'ow-pr-empty ow-pr-empty--error', state.error));
			selection_count.textContent = '';
			apply_btn.disabled = true;
			status_bar.textContent = '';

			return;
		}

		const query = state.filter.toLowerCase();
		const visible_items = state.items.filter((item) => !query || item.username.toLowerCase().includes(query));

		if (!visible_items.length) {
			body.appendChild(create_el('div', 'ow-pr-empty', 'No past usernames match your filter.'));
		} else {
			const list = create_el('ul', 'ow-pr-list');
			for (const item of visible_items) {
				const row = create_el('li', `ow-pr-row ow-pr-row--${item.status}`);
				const label = create_el('label', 'ow-pr-row-label');

				const checkbox = document.createElement('input');
				checkbox.type = 'checkbox';
				checkbox.className = 'ow-pr-checkbox';
				checkbox.checked = item.status === 'synced' ? true : Boolean(item.selected);
				checkbox.disabled = !is_actionable(item) || state.applying;
				checkbox.addEventListener('change', () => {
					item.selected = checkbox.checked;
					update_footer();
				});

				const name_wrap = create_el('span', 'ow-pr-name-wrap');
				const link = create_el('a', 'ow-pr-name', item.title);
				link.href = mw.util.getUrl(
					item.title,
					item.status === 'synced' || item.status === 'stale' ? { redirect: 'no' } : undefined
				);

				link.target = '_blank';
				link.rel = 'noopener noreferrer';

				if (item.status === 'missing') {
					link.classList.add('new');
				}

				name_wrap.appendChild(link);

				if (item.status === 'missing' && item.links_here_count > 0) {
					const wlh_link = create_el('a', 'ow-pr-wlh', 'what links here');
					wlh_link.href = mw.util.getUrl(`Special:WhatLinksHere/${item.title}`);
					wlh_link.target = '_blank';
					wlh_link.rel = 'noopener noreferrer';
					name_wrap.appendChild(wlh_link);
				}

				label.append(checkbox, name_wrap, render_badge(item));
				row.appendChild(label);
				list.appendChild(row);
			}
			body.appendChild(list);
		}

		status_bar.textContent = state.summary_text;
		update_footer();
	};

	const load_statuses = async () => {
		state.loading = true;
		state.error = null;
		state.summary_text = '';
		render();

		try {
			state.items = await inspect_past_usernames(api, config.canonical_title, config.past_usernames);
			state.loading = false;
			render();
		} catch (err) {
			state.loading = false;
			state.error = `Could not load redirect statuses: ${err.message}`;
			render();
		}
	};

	const apply_selected = async () => {
		const queue = get_selected_items();
		if (!queue.length || state.applying) { return; }

		state.applying = true;
		state.summary_text = `Applying 0 / ${queue.length}...`;
		render();

		let created = 0;
		let updated = 0;
		let failed = 0;
		let rate_limited = false;
		const redirect_text = `#REDIRECT [[${config.canonical_title}]]\n${REDIRECT_CATEGORY}`;

		for (let i = 0; i < queue.length; i++) {
			const item = queue[i];
			const is_create = item.status === 'missing';

			item.result_state = 'working';
			item.result_message = null;
			state.summary_text = `Applying ${i + 1} / ${queue.length} (${item.title})...`;
			render();

			const edit_params = {
				action: 'edit',
				formatversion: 2,
				title: item.title,
				text: redirect_text,
				summary: `${is_create ? 'Create' : 'Update'} past username redirect to [[${config.canonical_title}]] (PlayerRedirects)`,
			};

			if (is_create) {
				edit_params.createonly = true;
			} else {
				edit_params.nocreate = true;
				if (item.timestamp) {
					edit_params.basetimestamp = item.timestamp;
				}
			}

			try {
				await mw_api_call(api.postWithEditToken(edit_params));
				item.status = 'synced';
				item.current_target = normalize_title(config.canonical_title);
				item.selected = false;
				item.result_state = is_create ? 'created' : 'updated';

				if (is_create) {
					created++;
				} else {
					updated++;
				}
			} catch (err) {
				item.result_state = 'error';
				item.result_message = err.message;
				failed++;

				if (err.code === 'ratelimited') {
					rate_limited = true;

					break;
				}
			}
		}

		state.applying = false;
		const summary_parts = [];

		if (created > 0) { summary_parts.push(`Created ${created}`); }
		if (updated > 0) { summary_parts.push(`Updated ${updated}`); }
		if (failed > 0) { summary_parts.push(`Failed ${failed}`); }
		if (rate_limited) { summary_parts.push('Stopped early (rate limit reached)'); }

		state.summary_text = summary_parts.join(' · ') || 'No changes made.';
		render();
	};

	filter_input.addEventListener('input', () => {
		state.filter = filter_input.value.trim();
		render();
	});

	select_linked_btn.addEventListener('click', () => {
		for (const item of state.items) {
			if (is_actionable(item)) {
				item.selected = item.status === 'stale' || item.links_here_count > 0;
			}
		}
		render();
	});

	select_all_btn.addEventListener('click', () => {
		for (const item of state.items) {
			if (is_actionable(item)) {
				item.selected = true;
			}
		}
		render();
	});

	clear_btn.addEventListener('click', () => {
		for (const item of state.items) {
			if (is_actionable(item)) {
				item.selected = false;
			}
		}
		render();
	});

	refresh_btn.addEventListener('click', load_statuses);
	apply_btn.addEventListener('click', apply_selected);
	close_btn.addEventListener('click', close_modal);
	cancel_btn.addEventListener('click', close_modal);

	dialog.addEventListener('cancel', (event) => {
		if (state.applying) {
			event.preventDefault();
			return;
		}

		dialog.remove();
	});

	dialog.addEventListener('click', (event) => {
		if (event.target === dialog) {
			close_modal();
		}
	});

	dialog.showModal();
	load_statuses();
}

function init($content) {
	if (mw.config.get('wgAction') !== 'view' || mw.config.get('wgNamespaceNumber') !== 0) { return; }

	const root = ($content && $content[0]) || document;
	const meta_el = root.querySelector('.ow-player-redirects-meta');
	if (!meta_el) { return; }

	const past_usernames = parse_past_usernames(meta_el.getAttribute('data-past-usernames'));
	if (!past_usernames.length) { return; }

	const canonical_title = normalize_title( meta_el.getAttribute('data-canonical') || mw.config.get('wgPageName') );
	if (!canonical_title) { return; }

	const config = {
		canonical_title,
		user_id: meta_el.getAttribute('data-user-id') || '',
		past_usernames,
	};

	const slot = root.querySelector('.ow-player-redirects-slot');
	if (slot && !slot.querySelector('.ow-pr-trigger')) {
		const trigger = create_el('button', 'ow-pr-trigger');
		trigger.type = 'button';
		trigger.title = 'Manage past username redirects';
		trigger.setAttribute('aria-label', 'Manage past username redirects');
		trigger.addEventListener('click', () => open_redirect_dialog(config));
		slot.appendChild(trigger);
	}

	if (!document.getElementById('ca-ow-player-redirects')) {
		const portlet_link = mw.util.addPortletLink(
			'p-cactions',
			'#',
			'Manage redirects',
			'ca-ow-player-redirects',
			'Create or update redirects from Roblox past usernames'
		);

		if (portlet_link) {
			portlet_link.addEventListener('click', (event) => {
				event.preventDefault();
				open_redirect_dialog(config);
			});
		}
	}
}

mw.hook('wikipage.content').add(init);
