/* Display the original help page so its links, images and module-specific
 * content work just as they do when the topic is opened separately. */
(() => {
	const dialog = document.getElementById('gray_field_help');
	const title = dialog.querySelector('.ui_dialog_title span');
	const content = dialog.querySelector('.ui_dialog_body');
	dialog.querySelector('.ui_dialog_titles').append(content.firstElementChild);
	let observer, opener;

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

	document.addEventListener('click', event => {
		const link = event.target.closest('a.gray_field_help');
		// Modified clicks open the topic in its own tab or window.
		if (!link || event.defaultPrevented || event.button !== 0 ||
		    event.ctrlKey || event.metaKey || event.shiftKey || event.altKey ||
		    !window.webminUiWidgets?.openDialog) return;

		if (shell) shell.documentElement.append(dialog);
		dialog.setAttribute('aria-busy', 'true');
		const frame = dialog.ownerDocument.createElement('iframe');
		frame.title = title.textContent = link.textContent.trim();
		frame.addEventListener('load', () => {
			// Ignore a frame closed or replaced while loading.
			if (!dialog.open || frame.parentNode !== content) return;
			observer?.disconnect();
			dialog.removeAttribute('aria-busy');
			const doc = frame.contentDocument;
			if (!doc?.body) return;
			// A help page gives the dialog its title.
			if (doc.body.id === 'popup') {
				frame.title = title.textContent = doc.title;
				doc.body.classList.add('gray-help-content');
			}
			// Key events in the help document don't reach the parent dialog.
			doc.addEventListener('keydown', event => {
				if (event.key === 'Escape' && !event.defaultPrevented) {
					event.preventDefault();
					dialog.close();
				}
			});
			// The frame is as tall as the help page.
			const resize = () => {
				frame.style.height = Math.ceil(doc.body.getBoundingClientRect().height) + 'px';
			};
			resize();
			observer = new ResizeObserver(resize);
			observer.observe(doc.body);
		});
		frame.src = link.href;
		// The link opens normally when the dialog cannot.
		if (window.webminUiWidgets.openDialog(dialog, null, link)) {
			event.preventDefault();
			opener = link;
			content.replaceChildren(frame);
		}
	});
	dialog.addEventListener('close', () => {
		if (dialog.open) return;
		observer?.disconnect();
		content.replaceChildren();
		// Return the dialog to its own page and the focus to the link.
		if (shell && dialog.isConnected) {
			document.body.append(dialog);
			opener?.focus();
		}
	});
})();
