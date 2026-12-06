extends RefCounted

# Web clipboard fallback + Playwright QA bridge (window.__dead_reckoning_qa).
# Works safely in both Web (JavaScriptBridge) and native/headless builds.

var _ready: bool = false
var _on_load_script: Callable = Callable()
var _on_start_run: Callable = Callable()
var _on_get_result: Callable = Callable()
var _on_verify_score: Callable = Callable()
var _pending_paste_cb: Callable = Callable()

# Retain JavaScriptObject callbacks so Godot's GC does not collect them while JS holds references.
var _js_cb_is_ready: Variant = null
var _js_cb_load_script: Variant = null
var _js_cb_start_run: Variant = null
var _js_cb_get_result: Variant = null
var _js_cb_verify_score: Variant = null
var _js_cb_paste_result: Variant = null


func configure_qa_handlers(
	on_load_script: Callable,
	on_start_run: Callable,
	on_get_result: Callable,
	on_verify_score: Callable = Callable()
) -> void:
	_on_load_script = on_load_script
	_on_start_run = on_start_run
	_on_get_result = on_get_result
	_on_verify_score = on_verify_score


func set_ready(ready_flag: bool) -> void:
	_ready = ready_flag
	if OS.has_feature("web"):
		_install_js_qa_object()


func qa_is_ready() -> bool:
	return _ready


func qa_load_script(src: String) -> Dictionary:
	if not _on_load_script.is_valid():
		return {"ok": false, "errors": [{"line": 0, "message": "QA load_script handler not configured."}]}
	return _on_load_script.call(src)


func qa_start_run(level_id: String, seed_value: int, mode: String) -> Dictionary:
	if not _on_start_run.is_valid():
		return {"ok": false, "error": "QA start_run handler not configured."}
	return _on_start_run.call(level_id, seed_value, mode)


func qa_get_result_json() -> String:
	if not _on_get_result.is_valid():
		return JSON.stringify({"ready": _ready, "status": "UNINITIALIZED"})
	var data: Variant = _on_get_result.call()
	if data is String:
		return data
	return JSON.stringify(data)


func qa_verify_score() -> Dictionary:
	if not _on_verify_score.is_valid():
		return {"verdict": "MISMATCH", "verified": false, "reasons": ["QA verify_score handler not configured."]}
	return _on_verify_score.call()


func copy_text(text: String) -> bool:
	if DisplayServer.get_name() != "headless":
		DisplayServer.clipboard_set(text)
	if OS.has_feature("web"):
		_web_copy_with_fallback(text)
	return true


func request_paste(on_pasted: Callable) -> void:
	if not on_pasted.is_valid():
		return
	if not OS.has_feature("web"):
		var clip: String = ""
		if DisplayServer.get_name() != "headless":
			clip = DisplayServer.clipboard_get()
		on_pasted.call(clip)
		return

	var direct_clip: String = DisplayServer.clipboard_get()
	if not direct_clip.is_empty():
		on_pasted.call(direct_clip)
		return

	_open_web_paste_fallback(on_pasted)


func _install_js_qa_object() -> void:
	if not OS.has_feature("web"):
		return
	if _js_cb_is_ready != null:
		return

	_js_cb_is_ready = JavaScriptBridge.create_callback(_js_on_is_ready)
	_js_cb_load_script = JavaScriptBridge.create_callback(_js_on_load_script)
	_js_cb_start_run = JavaScriptBridge.create_callback(_js_on_start_run)
	_js_cb_get_result = JavaScriptBridge.create_callback(_js_on_get_result)
	_js_cb_verify_score = JavaScriptBridge.create_callback(_js_on_verify_score)

	var win: Variant = JavaScriptBridge.get_interface("window")
	if win == null:
		return
	win.__dr_cb_is_ready = _js_cb_is_ready
	win.__dr_cb_load_script = _js_cb_load_script
	win.__dr_cb_start_run = _js_cb_start_run
	win.__dr_cb_get_result = _js_cb_get_result
	win.__dr_cb_verify_score = _js_cb_verify_score

	JavaScriptBridge.eval("""
		(function() {
			window.__dead_reckoning_qa = {
				is_ready: function() {
					return Boolean(window.__dr_cb_is_ready());
				},
				load_script: function(src) {
					var raw = window.__dr_cb_load_script(String(src || ""));
					try { return JSON.parse(raw); } catch (_) { return { ok: false, raw: raw }; }
				},
				start_run: function(level_id, seed, mode) {
					var s = (seed === undefined || seed === null || seed === "") ? -1 : Number(seed);
					var raw = window.__dr_cb_start_run(String(level_id || "calibration"), s, String(mode || "autopilot"));
					try { return JSON.parse(raw); } catch (_) { return { ok: false, raw: raw }; }
				},
				get_result: function() {
					return String(window.__dr_cb_get_result());
				},
				verify_score: function() {
					var raw = window.__dr_cb_verify_score();
					try { return JSON.parse(raw); } catch (_) { return { verdict: "MISMATCH", verified: false, raw: raw }; }
				}
			};
		})();
	""", true)


func _js_on_is_ready(_args: Array) -> bool:
	return qa_is_ready()


func _js_on_load_script(args: Array) -> String:
	var src: String = str(args[0]) if args.size() > 0 else ""
	return JSON.stringify(qa_load_script(src))


func _js_on_start_run(args: Array) -> String:
	var level_id: String = str(args[0]) if args.size() > 0 else "calibration"
	var seed_val: int = -1
	if args.size() > 1 and args[1] != null:
		var raw_seed: Variant = args[1]
		var t: int = typeof(raw_seed)
		if t == TYPE_INT:
			seed_val = int(raw_seed)
		elif t == TYPE_FLOAT:
			var f: float = raw_seed
			if not is_finite(f) or floor(f) != f:
				return JSON.stringify({"ok": false, "error": "Invalid non-integral seed value."})
			seed_val = int(f)
		else:
			return JSON.stringify({"ok": false, "error": "Invalid seed type."})
	var mode: String = str(args[2]) if args.size() > 2 else "autopilot"
	return JSON.stringify(qa_start_run(level_id, seed_val, mode))


func _js_on_get_result(_args: Array) -> String:
	return qa_get_result_json()


func _js_on_verify_score(_args: Array) -> String:
	return JSON.stringify(qa_verify_score())


func _web_copy_with_fallback(text: String) -> void:
	var encoded: String = JSON.stringify(text)
	JavaScriptBridge.eval("""
		(function(payload) {
			function showCopyOverlay(content) {
				var existing = document.getElementById('dr-clipboard-overlay');
				if (existing) existing.remove();
				var backdrop = document.createElement('div');
				backdrop.id = 'dr-clipboard-overlay';
				backdrop.style.cssText = 'position:fixed;inset:0;background:rgba(10,14,22,0.82);display:flex;align-items:center;justify-content:center;z-index:99999;font-family:monospace;';
				var box = document.createElement('div');
				box.style.cssText = 'background:#141a24;border:1px solid #3c4d66;border-radius:6px;padding:14px;width:min(640px,90vw);color:#e6edf7;';
				var title = document.createElement('div');
				title.textContent = 'Copy Script (Ctrl+C / Cmd+C)';
				title.style.cssText = 'margin-bottom:8px;font-weight:bold;';
				var ta = document.createElement('textarea');
				ta.value = content;
				ta.readOnly = true;
				ta.style.cssText = 'width:100%;height:240px;background:#0c1118;color:#dbe7ff;border:1px solid #2b384d;padding:8px;font-family:monospace;box-sizing:border-box;';
				var btn = document.createElement('button');
				btn.textContent = 'Close';
				btn.style.cssText = 'margin-top:8px;padding:6px 14px;cursor:pointer;';
				btn.onclick = function() { backdrop.remove(); };
				box.appendChild(title);
				box.appendChild(ta);
				box.appendChild(btn);
				backdrop.appendChild(box);
				document.body.appendChild(backdrop);
				ta.focus();
				ta.select();
			}
			if (navigator.clipboard && navigator.clipboard.writeText) {
				navigator.clipboard.writeText(payload).catch(function() { showCopyOverlay(payload); });
			} else {
				showCopyOverlay(payload);
			}
		})(%s);
	""" % encoded, true)


func _open_web_paste_fallback(on_pasted: Callable) -> void:
	_pending_paste_cb = on_pasted
	if _js_cb_paste_result == null:
		_js_cb_paste_result = JavaScriptBridge.create_callback(_js_on_paste_result)
	var win: Variant = JavaScriptBridge.get_interface("window")
	if win == null:
		return
	win.__dr_cb_paste_result = _js_cb_paste_result

	JavaScriptBridge.eval("""
		(function() {
			function showPasteOverlay() {
				var existing = document.getElementById('dr-clipboard-overlay');
				if (existing) existing.remove();
				var backdrop = document.createElement('div');
				backdrop.id = 'dr-clipboard-overlay';
				backdrop.style.cssText = 'position:fixed;inset:0;background:rgba(10,14,22,0.82);display:flex;align-items:center;justify-content:center;z-index:99999;font-family:monospace;';
				var box = document.createElement('div');
				box.style.cssText = 'background:#141a24;border:1px solid #3c4d66;border-radius:6px;padding:14px;width:min(640px,90vw);color:#e6edf7;';
				var title = document.createElement('div');
				title.textContent = 'Paste Script (Ctrl+V / Cmd+V), then click Apply';
				title.style.cssText = 'margin-bottom:8px;font-weight:bold;';
				var ta = document.createElement('textarea');
				ta.placeholder = 'Paste DSL script here...';
				ta.style.cssText = 'width:100%;height:240px;background:#0c1118;color:#dbe7ff;border:1px solid #2b384d;padding:8px;font-family:monospace;box-sizing:border-box;';
				var row = document.createElement('div');
				row.style.cssText = 'margin-top:8px;display:flex;gap:8px;justify-content:flex-end;';
				var cancelBtn = document.createElement('button');
				cancelBtn.textContent = 'Cancel';
				cancelBtn.style.cssText = 'padding:6px 14px;cursor:pointer;';
				cancelBtn.onclick = function() { backdrop.remove(); };
				var applyBtn = document.createElement('button');
				applyBtn.textContent = 'Apply';
				applyBtn.style.cssText = 'padding:6px 14px;cursor:pointer;font-weight:bold;';
				applyBtn.onclick = function() {
					var val = ta.value;
					backdrop.remove();
					window.__dr_cb_paste_result(val);
				};
				row.appendChild(cancelBtn);
				row.appendChild(applyBtn);
				box.appendChild(title);
				box.appendChild(ta);
				box.appendChild(row);
				backdrop.appendChild(box);
				document.body.appendChild(backdrop);
				ta.focus();
			}
			if (navigator.clipboard && navigator.clipboard.readText) {
				navigator.clipboard.readText().then(function(txt) {
					if (txt && txt.length > 0) {
						window.__dr_cb_paste_result(txt);
					} else {
						showPasteOverlay();
					}
				}).catch(function() { showPasteOverlay(); });
			} else {
				showPasteOverlay();
			}
		})();
	""", true)


func _js_on_paste_result(args: Array) -> void:
	var pasted: String = str(args[0]) if args.size() > 0 else ""
	if _pending_paste_cb.is_valid():
		var cb: Callable = _pending_paste_cb
		_pending_paste_cb = Callable()
		cb.call(pasted)
