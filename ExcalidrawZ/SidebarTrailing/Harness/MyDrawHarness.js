((command, input) => {
    const helper = window.excalidrawZHelper;
    const api = helper?._api;
    if (!api || api.getAppState().viewModeEnabled) {
        throw new Error("Open an editable canvas first.");
    }

    const elements = api.getSceneElements();
    const byID = new Map(elements.map(element => [element.id, element]));
    const selection = new Set(helper.getSelectedElementIds());
    const metadata = element => element?.customData?.myDrawHarness;
    const textOf = element => element?.originalText ?? element?.text ?? "";
    const labelOf = element => byID.get(element.boundElements?.find(binding => binding.type === "text")?.id);
    const cards = new Map();
    const textCards = new Map();
    const frameCards = new Map();
    function fingerprint(text) {
        let hash = 2166136261;
        for (let index = 0; index < text.length; index++) {
            hash = Math.imul(hash ^ text.charCodeAt(index), 16777619);
        }
        return [text.length, (hash >>> 0).toString(16)].join("-");
    }

    function signatureOf(card, legacy = false) {
        const attachment = card.attachment && (legacy
            ? { digest: card.attachment.digest, path: card.attachment.path }
            : { path: card.attachment.path, digest: card.attachment.digest });
        const fields = [card.title, card.body, card.pages, card.page, attachment];
        if (card.sourceUnavailable) fields.push("unavailable");
        return fingerprint(JSON.stringify(fields));
    }

    const stalePrefix = "⚠ Stale\n";

    for (const element of elements) {
        const meta = metadata(element);
        if (!meta || !["material", "excerpt", "anchor", "output"].includes(meta.kind)) continue;
        const labelElement = labelOf(element);
        const labelText = textOf(labelElement);
        if (labelElement) textCards.set(labelElement.id, element.id);
        const editedLabel = meta.badge && labelText.startsWith(stalePrefix)
            ? labelText.slice(stalePrefix.length) : labelText;
        const body = labelText !== meta.label && labelElement && meta.kind !== "anchor"
            ? editedLabel : (meta.body ?? "");
        const card = { ...meta, id: element.id, body };
        cards.set(element.id, { ...card, signature: signatureOf(card) });
        if (element.frameId) {
            if (!frameCards.has(element.frameId)) frameCards.set(element.frameId, []);
            frameCards.get(element.frameId).push(element.id);
        }
    }

    const incoming = new Map();
    for (const element of elements) {
        if (element.type !== "arrow" || !element.startBinding || !element.endBinding) continue;
        const start = element.startBinding.elementId;
        const end = element.endBinding.elementId;
        if (!byID.has(start) || !byID.has(end) || !element.endArrowhead) continue;
        if (!incoming.has(end)) incoming.set(end, []);
        incoming.get(end).push(start);
    }

    function contextFor(seed, depth) {
        const distances = new Map(seed.map(id => [id, 0]));
        const queue = [...distances.keys()];
        for (let index = 0; index < queue.length; index++) {
            const id = queue[index];
            const distance = distances.get(id);
            if (distance >= depth) continue;
            for (const parent of incoming.get(id) ?? []) {
                if (distances.has(parent)) continue;
                distances.set(parent, distance + 1);
                queue.push(parent);
            }
        }
        const scope = queue.flatMap(id => [id, ...(frameCards.get(id) ?? [])]);
        const result = new Set(scope.filter(id => cards.get(id)?.kind !== "anchor" && cards.has(id)));
        for (const card of cards.values()) {
            if (card.pinned) result.add(card.id);
        }
        return [...result];
    }

    function staleCards() {
        const stale = new Set();
        const dependents = new Map();
        for (const card of cards.values()) {
            if (card.kind !== "output") continue;
            for (const [parent, signature] of Object.entries(card.dependencies ?? {})) {
                const source = cards.get(parent);
                if (!source || (source.signature !== signature && signatureOf(source, true) !== signature)) {
                    stale.add(card.id);
                }
                if (!dependents.has(parent)) dependents.set(parent, []);
                dependents.get(parent).push(card.id);
            }
        }
        for (const id of stale) {
            for (const child of dependents.get(id) ?? []) stale.add(child);
        }
        return stale;
    }

    const stale = staleCards();

    function id() {
        return "harness-" + Array.from(crypto.getRandomValues(new Uint32Array(4)), value => value.toString(16).padStart(8, "0")).join("");
    }

    const palettes = {
        material: ["#3b6c8d", "#edf6fd"],
        excerpt: ["#8a661f", "#fff4d8"],
        anchor: ["#6950a6", "#f1eafd"],
        output: ["#297366", "#e6f6ee"]
    };

    function makeCard(card, x, y, width, height) {
        const [strokeColor, backgroundColor] = card.pinned ? palettes.anchor :
            card.fileType === "PDF" ? palettes.excerpt : palettes[card.kind];
        const prefix = card.kind === "anchor" ? "✦" : card.page ? "PDF · p." + card.page :
            card.pinned ? "PINNED" : (card.fileType ?? "NOTE");
        const summary = card.preview ?? "";
        const title = card.title.length > 44 ? card.title.slice(0, 42) + "…" : card.title;
        const label = card.kind === "output" ? summary :
            prefix + "\n" + title + (summary ? "\n\n" + summary : "");
        return {
            id: card.id || id(), x, y, width, height, type: "rectangle",
            strokeColor, backgroundColor, fillStyle: "solid", strokeWidth: 1.5,
            roughness: 0, roundness: { type: 3 },
            customData: { myDrawHarness: { ...card, label } },
            label: { text: label, fontFamily: card.kind === "anchor" ? 5 : 6, fontSize: 17, strokeColor: "#20364a" }
        };
    }

    function updateCard(patch, card, badge, labelOverride) {
        const element = byID.get(card.id);
        const label = labelOf(element);
        const skeleton = makeCard(card, element.x, element.y, element.width, element.height);
        const content = labelOverride ?? skeleton.label.text;
        const text = badge ? stalePrefix + content : content;
        const [rendered] = label ? helper.createElements([{
            ...label, text, originalText: text, width: label.width, height: undefined
        }], { regenerateIds: false }) : [];
        if (rendered) {
            patch.set(label.id, { text: rendered.text, originalText: rendered.originalText, height: rendered.height });
        }
        const { signature, stale, ...savedCard } = card;
        patch.set(card.id, {
            customData: { ...element.customData, myDrawHarness: { ...savedCard, label: text, badge } }
        });
        cards.set(card.id, { ...card, badge, signature: signatureOf(card) });
    }

    function updateStaleBadges(patch) {
        const next = staleCards();
        for (const card of cards.values()) {
            if (card.kind === "output" && Boolean(card.badge) !== next.has(card.id)) {
                const label = labelOf(byID.get(card.id));
                const text = label ? textOf(label) : card.body;
                const content = card.badge && text.startsWith(stalePrefix) ? text.slice(stalePrefix.length) : text;
                updateCard(patch, card, next.has(card.id), content);
            }
        }
    }

    function wire(source, target, dashed = false) {
        const x = source.x + source.width + 4;
        const y = source.y + source.height / 2;
        const dx = target.x - x - 4;
        const dy = target.y + target.height / 2 - y;
        return {
            id: id(), type: "arrow", x, y, width: Math.abs(dx), height: Math.abs(dy),
            points: [[0, 0], [dx, dy]], start: { id: source.id }, end: { id: target.id },
            strokeColor: dashed ? "#538b7d" : "#7761b0", strokeWidth: 1.5,
            strokeStyle: dashed ? "dashed" : "solid", roughness: 0
        };
    }

    function placeRightOfScene() {
        const app = api.getAppState();
        const x = elements.length ? Math.max(...elements.map(item => item.x + item.width)) + 92 : 0;
        const y = elements.length ? Math.min(...elements.map(item => item.y)) : 0;
        return { x: Math.max(x, -app.scrollX + 80), y };
    }

    function insert(skeletons, focusIDs) {
        const additions = helper.createElements(skeletons, { regenerateIds: false });
        helper.addElements(additions, { captureUpdate: "IMMEDIATELY" });
        if (focusIDs.length) {
            helper.focusElements(focusIDs, {
                mode: "fitContent", canvasOffsets: { top: 85, right: 60, bottom: 55, left: 84 }
            });
        }
    }

    switch (command) {
        case "read": {
            const selected = [...new Set([...selection].flatMap(id => [textCards.get(id) ?? id, ...(frameCards.get(id) ?? [])]))];
            const target = selected.length === 1 ? byID.get(selected[0]) : null;
            const editableText = target?.type === "text" && !target.containerId
                ? { id: target.id, body: textOf(target) } : null;
            return {
                cards: [...cards.values()].map(card => ({ ...card, stale: stale.has(card.id) })),
                selected, context: contextFor(selected, input.depth),
                editableText,
                selectedDrawing: elements.filter(element =>
                    selection.has(element.id) && !cards.has(element.id) && !textCards.has(element.id)
                        && !frameCards.has(element.id)
                ).map(element => ({
                    id: element.id, type: element.type, x: element.x, y: element.y,
                    width: element.width, height: element.height, text: element.text,
                    start: element.startBinding?.elementId, end: element.endBinding?.elementId
                }))
            };
        }

        case "syncSources": {
            const patch = new Map();
            for (const update of input) {
                const card = cards.get(update.id);
                if (!card?.sourcePath || card.signature !== update.expectedSignature) continue;
                updateCard(patch, {
                    ...card, attachment: update.attachment, preview: update.preview,
                    sourceUnavailable: update.unavailable
                }, false);
            }
            updateStaleBadges(patch);
            if (!patch.size) return false;
            helper.replaceAllElements(applyPatches(api.getSceneElementsIncludingDeleted(), patch),
                { captureUpdate: "NEVER" });
            return true;
        }

        case "snapshot": {
            const ids = new Set(input.ids);
            const selected = elements.filter(element => ids.has(element.id));
            if (!selected.length) throw new Error("The selected drawing was removed.");
            const width = Math.max(...selected.map(element => element.x + element.width))
                - Math.min(...selected.map(element => element.x));
            const height = Math.max(...selected.map(element => element.y + element.height))
                - Math.min(...selected.map(element => element.y));
            return helper.exportElementsToBlob(selected, api.getFiles(), {
                mimeType: "image/png", exportPadding: 40, withBackground: true,
                exportScale: Math.min(1, 1536 / (Math.max(width, height) + 80))
            }).then(result => result.blobData);
        }

        case "materials": {
            const { x, y } = placeRightOfScene();
            const materials = input.cards.map((card, index) => makeCard(card, x, y + 158 * index, 280, 124));
            insert(materials, materials.map(card => card.id));
            return materials.map(card => card.id);
        }

        case "demo": {
            const { x, y } = placeRightOfScene();
            const materials = input.cards.map((card, index) => makeCard(card, x, y + 157 * index, 280, 124));
            const anchor = makeCard(input.anchor, x + 421, y + 164, 216, 105);
            const intro = {
                id: id(), type: "text", text: input.editable, x: x + 418, y: y + 355,
                width: 246, autoResize: false, fontFamily: 5, fontSize: 17, strokeColor: "#526177"
            };
            insert([...materials, anchor, intro, ...materials.map(card => wire(card, anchor))],
                [...materials.map(card => card.id), anchor.id, intro.id]);
            helper.setSelectedElementIds([anchor.id]);
            return anchor.id;
        }

        case "select": {
            const target = byID.get(input.id);
            if (!target) throw new Error("This card was removed from the canvas.");
            helper.focusElements([target.id], { mode: "center" });
            helper.setSelectedElementIds([target.id]);
            return true;
        }

        case "pin": {
            const card = byID.get(input.id);
            const meta = metadata(card);
            if (!meta || !["material", "excerpt"].includes(meta.kind)) {
                throw new Error("Select a material or PDF excerpt first.");
            }
            const pinned = !meta.pinned;
            helper.updateElements([{
                id: card.id,
                updates: { customData: { ...card.customData, myDrawHarness: { ...meta, pinned } },
                    strokeColor: pinned ? "#7650a6" : palettes[meta.kind][0], strokeWidth: pinned ? 2.5 : 1.5 }
            }]);
            return true;
        }

        case "saveThread":
        case "accept": {
            const reviewOnly = command === "saveThread";
            const parent = byID.get(input.parentID);
            const previous = cards.get(input.anchor.id);
            if (input.existingAnchor && previous?.kind !== "anchor") {
                throw new Error("The thread was removed. Select another card and generate again.");
            }
            if ((previous?.turns?.length ?? 0) !== input.expectedTurnCount) {
                throw new Error("The thread changed. Reopen it before continuing.");
            }
            for (const [parentID, signature] of Object.entries(reviewOnly ? {} : input.output?.dependencies ?? {})) {
                if (cards.get(parentID)?.signature !== signature ||
                    stale.has(parentID) !== input.staleSources.includes(parentID)) {
                    throw new Error("The source material changed. Generate a new proposal.");
                }
            }

            const all = api.getSceneElementsIncludingDeleted();
            const { x, y } = placeRightOfScene();
            const anchor = previous ? byID.get(previous.id) : makeCard(input.anchor, x, parent?.y ?? y, 216, 105);
            const additions = previous ? [] : [anchor];
            const patch = new Map();
            const links = [];
            if (!previous) {
                for (const sourceId of Object.keys(input.output.dependencies ?? {})) {
                    if (cards.has(sourceId) && !cards.get(sourceId)?.pinned) {
                        links.push(wire(byID.get(sourceId), anchor));
                    }
                }
            }
            if (previous) {
                patch.set(previous.id, { customData: { ...anchor.customData, myDrawHarness: {
                    ...metadata(anchor), turns: input.anchor.turns
                } } });
            }
            if (!reviewOnly && input.outputSignature) {
                const target = cards.get(input.output.id);
                if (target?.kind !== "output" || target.signature !== input.outputSignature) {
                    throw new Error("The original output changed. Recompute it again.");
                }
                updateCard(patch, { ...target, ...input.output }, false);
                updateStaleBadges(patch);
            } else if (!reviewOnly && input.rewrite) {
                const target = byID.get(input.rewrite.id);
                if (target?.type !== "text" || target.containerId || textOf(target) !== input.rewrite.body) {
                    throw new Error("The original text changed. Generate a new proposal.");
                }
                const [text] = helper.createElements([{
                    ...target, text: input.replacement, originalText: input.replacement,
                    width: target.autoResize ? undefined : target.width,
                    height: undefined, autoResize: target.autoResize
                }], { regenerateIds: false });
                patch.set(target.id, {
                    text: text.text, originalText: text.originalText, width: text.width, height: text.height
                });
            } else if (!reviewOnly) {
                const output = makeCard(input.output, Math.max(x, anchor.x + anchor.width + 104),
                    anchor.y, 350, 162);
                additions.push(output, {
                    id: id(), type: "frame", name: input.output.title, children: [output.id],
                    x: output.x - 16, y: output.y - 16, width: output.width + 32, height: output.height + 32
                });
                links.push(wire(anchor, output, true));
            }

            const converted = helper.createElements(additions, { regenerateIds: false });
            const newElements = new Map(converted.map(element => [element.id, element]));
            for (const { start, end, ...skeleton } of links) {
                const [arrow] = helper.createElements([skeleton], { regenerateIds: false });
                arrow.startBinding = { elementId: start.id, fixedPoint: [1, 0.5], mode: "orbit" };
                arrow.endBinding = { elementId: end.id, fixedPoint: [0, 0.5], mode: "orbit" };
                for (const endpoint of [start.id, end.id]) {
                    const newElement = newElements.get(endpoint);
                    const updates = newElement ?? patch.get(endpoint) ?? {};
                    updates.boundElements = [
                        ...(updates.boundElements ?? byID.get(endpoint)?.boundElements ?? []),
                        { id: arrow.id, type: "arrow" }
                    ];
                    if (!newElement) patch.set(endpoint, updates);
                }
                converted.push(arrow);
            }

            helper.replaceAllElements([...applyPatches(all, patch), ...converted]);
            const targetID = reviewOnly ? anchor.id : (input.rewrite?.id ?? input.output.id);
            helper.focusElements([...Object.keys(input.output.dependencies ?? {}), anchor.id, targetID], {
                mode: "fitContent", canvasOffsets: { top: 85, right: 60, bottom: 55, left: 84 }
            });
            helper.setSelectedElementIds([anchor.id]);
            return targetID;
        }

        default:
            throw new Error("Unknown canvas action.");
    }

    function applyPatches(all, updates) {
        return all.map(element => {
            const patch = updates.get(element.id);
            if (!patch) return element;
            return {
                ...element, ...patch, version: element.version + 1,
                versionNonce: crypto.getRandomValues(new Uint32Array(1))[0],
                updated: Date.now()
            };
        });
    }
})
