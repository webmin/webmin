/* Show help topics and choosers in one dialog. Each is the page it would be
 * in a window of its own, so its links, images and module-specific content
 * keep working. */
(() => {
	const dialog = document.getElementById('gray_frame_dialog');
	const title = dialog.querySelector('.ui_dialog_title span');
	const content = dialog.querySelector('.ui_dialog_body');
	const width = dialog.style.getPropertyValue('--ui-dialog-width');
	dialog.querySelector('.ui_dialog_titles').append(content.firstElementChild);
	let observer, opener, foot, sync;
	// A page title loses the dots that a window title ends with.
	const heading = text => text.replace(/\s*(\.{2,}|\u2026)\s*$/, '');

	// A native modal blocks only its own document. Host it above both frames.
	const shell = window.frameElement?.matches('frameset > frame[name="right"]') &&
		window.parent.document;
	if (shell) {
		// The frameset can outlive a theme update in the content frame.
		for (const file of ['gray-theme.css', 'css/ui-lib.css']) {
			const selector = `link[rel="stylesheet"][href*="/unauthenticated/${file}"]`;
			const source = document.querySelector(selector);
			const current = shell.querySelector(selector);
			if (!current) shell.head.append(source.cloneNode());
			else if (current.href !== source.href) current.href = source.href;
		}
		// The widget's delegated click handler lives in the original document.
		dialog.addEventListener('click', event => {
			if (event.target.closest('[data-ui-dialog-close]') || event.target === dialog) {
				dialog.close();
			}
		});
		window.addEventListener('pagehide', () => {
			if (dialog.open) dialog.close();
			dialog.remove();
		});
	}

	// Key presses in a framed page don't reach the dialog. A chooser is made
	// of frames that reload, so each new page is watched in turn.
	const watch = (view, chooser) => {
		const doc = view.document;
		doc.addEventListener('keydown', event => {
			if (event.key === 'Escape' && !event.defaultPrevented) {
				event.preventDefault();
				dialog.close();
			}
		});
		if (!chooser) return;
		doc.body?.classList.add('gray-chooser-content');
		// The theme draws a line before a list in a second column.
		if (view.frameElement?.closest('frameset[cols] > :not(:first-child)')) {
			doc.body?.classList.add('gray-chooser-column');
		}
		// A click in a list can change what the footer shows.
		doc.addEventListener('click', () => setTimeout(() => sync?.(), 0));
		for (const inner of doc.querySelectorAll('frame')) {
			inner.addEventListener('load', () => watch(inner.contentWindow, true));
			if (inner.contentDocument?.readyState === 'complete') {
				watch(inner.contentWindow, true);
			}
		}
	};

	// The buttons at the bottom of a chooser are in a frame of their own.
	// The dialog shows them as its footer, where each control stands in for
	// one in that frame, and hides the frame. Frame borders are removed,
	// since the theme draws its own lines.
	const footer = view => {
		const bar = view.document.querySelector('frame[scrolling="no"]');
		const set = bar?.parentElement;
		if (!bar?.contentDocument || !set?.rows) return;
		set.rows = set.rows.replace(/[^,]*$/, '0');
		for (const frames of view.document.querySelectorAll('frameset')) {
			frames.setAttribute('border', '0');
			frames.setAttribute('frameborder', '0');
		}
		foot = dialog.ownerDocument.createElement('footer');
		foot.className = 'ui_dialog_foot';
		const texts = [];
		const controls = 'input[type="text"], input[type="button"], input[type="submit"]';
		for (const control of bar.contentDocument.querySelectorAll(controls)) {
			const text = control.type === 'text';
			const stand = dialog.ownerDocument.createElement(text ? 'input' : 'button');
			stand.type = text ? 'text' : 'button';
			if (text) {
				// Keep the editable path before the buttons in tab order.
				stand.setAttribute('aria-label', title.textContent);
				texts.push([stand, control]);
				stand.addEventListener('input', () => control.value = stand.value);
				stand.addEventListener('keydown', event => {
					if (event.key !== 'Enter') return;
					// Closing restores focus to the button that opened the chooser.
					event.preventDefault();
					foot.querySelector('button')?.click();
				});
				foot.prepend(stand);
			} else {
				// Reuse each button's original action and translated label.
				stand.textContent = control.value;
				stand.addEventListener('click', () => control.click());
				foot.append(stand);
			}
		}
		foot.querySelector('button')?.classList.add('primary');
		sync = () => {
			for (const [to, from] of texts) to.value = from.value;
		};
		sync();
		content.after(foot);
	};

	// show(url, name, trigger, [chooser]) opens a page in the dialog. A
	// chooser has a fixed size and is given the fields it fills in.
	const show = (url, name, trigger, chooser) => {
		if (shell) shell.documentElement.append(dialog);
		foot?.remove();
		foot = sync = null;
		dialog.setAttribute('aria-busy', 'true');
		dialog.dataset.mode = chooser ? 'chooser' : 'help';
		dialog.style.setProperty('--ui-dialog-width',
			chooser ? chooser.width + 'px' : width);
		const frame = dialog.ownerDocument.createElement('iframe');
		frame.title = title.textContent = heading(name);
		if (chooser) {
			frame.style.height = chooser.height + 'px';
			frame.chooserOpener = chooser.fields;
			frame.chooserClose = () => dialog.close();
		}
		frame.addEventListener('load', () => {
			// Ignore a frame closed or replaced while loading.
			if (!dialog.open || frame.parentNode !== content) return;
			observer?.disconnect();
			dialog.removeAttribute('aria-busy');
			const doc = frame.contentDocument;
			if (!doc?.body) return;
			watch(frame.contentWindow, !!chooser);
			// A chooser names itself and keeps its size.
			if (chooser) {
				// A chooser's frameset has no stylesheet, so a frame that
				// bounces when scrolled past its end would show white.
				const inner = doc.querySelector('frame')?.contentDocument?.body;
				if (inner) {
					doc.documentElement.style.background =
						inner.ownerDocument.defaultView.getComputedStyle(inner).backgroundColor;
				}
				if (doc.title) frame.title = title.textContent = heading(doc.title);
				if (!foot) footer(frame.contentWindow);
				return;
			}
			// A help page gives the dialog its title.
			if (doc.body.id === 'popup') {
				frame.title = title.textContent = heading(doc.title);
				doc.body.classList.add('gray-help-content');
			}
			// The frame is as tall as the help page.
			const resize = () => {
				frame.style.height = Math.ceil(doc.body.getBoundingClientRect().height) + 'px';
			};
			resize();
			observer = new ResizeObserver(resize);
			observer.observe(doc.body);
		});
		frame.src = url;
		// A veto leaves the help link or chooser button to open its popup.
		if (!window.webminUiWidgets.openDialog(dialog, null, trigger)) {
			if (shell) document.body.append(dialog);
			return false;
		}
		opener = trigger;
		content.replaceChildren(frame);
		return true;
	};

	document.addEventListener('click', event => {
		const link = event.target.closest('a.gray_field_help');
		// Modified clicks open the topic in its own tab or window.
		if (!link || event.defaultPrevented || event.button !== 0 ||
		    event.ctrlKey || event.metaKey || event.shiftKey || event.altKey ||
		    !window.webminUiWidgets?.openDialog) return;
		if (show(link.href, link.textContent.trim(), link)) event.preventDefault();
	});

	// A chooser button opens a window from its own click handler. Catching
	// the click on its way down keeps that handler from running.
	document.addEventListener('click', event => {
		const button = event.target.closest('[data-chooser]');
		if (!button || !window.webminUiWidgets?.openDialog) return;
		let spec;
		try { spec = JSON.parse(button.dataset.chooser); } catch (e) { return; }
		const form = spec.form == null ? null : document.forms[spec.form];
		const fields = {};
		let url = spec.url;
		for (const [name, input, param, prop] of spec.fields) {
			// An extra form on the page can shift an older caller's index.
			const field = form?.elements[input] ?? button.form?.elements[input];
			// Leave a field the form does not have to the button's window.
			if (!(field instanceof Element)) return;
			fields[name] = field;
			url += (url.includes('?') ? '&' : '?') + param + '=' +
				encodeURIComponent(field[prop || 'value']);
		}
		if (show(url, spec.title || '', button, { ...spec, fields })) {
			event.preventDefault();
			event.stopPropagation();
		}
	}, true);

	dialog.addEventListener('close', () => {
		if (dialog.open) return;
		observer?.disconnect();
		content.replaceChildren();
		foot?.remove();
		foot = sync = null;
		// Return the dialog to its own page and the focus to its opener.
		if (shell && dialog.isConnected) document.body.append(dialog);
		opener?.focus();
	});
})();
