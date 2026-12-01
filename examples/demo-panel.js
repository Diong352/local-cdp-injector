/**
 * demo-panel.js —— 最小可用的注入脚本示例
 *
 * 它做三件事，也正好演示了写这类脚本的三个约定：
 *   1) 设一个全局标记 window.__INJECTED__，注入器靠它判断"脚本还在不在"；
 *   2) 自己判重，重复执行不会插出第二个面板；
 *   3) 用 Shadow DOM 装 UI，不会和页面样式打架。
 *
 * 注入后右下角会出现一个小面板，显示：页面标题、访问时长、页面里的 <video>/<iframe> 数量。
 */
(function () {
  if (window.__INJECTED_PANEL__) {
    // 已经注入过了：只刷新内容，不重复创建
    if (typeof window.__INJECTED_PANEL__.update === 'function') window.__INJECTED_PANEL__.update();
    return;
  }

  // 注入器默认用这个表达式探活
  window.__INJECTED__ = true;

  var started = Date.now();
  var count = Number(sessionStorage.getItem('cdp_inject_count') || '0') + 1;
  sessionStorage.setItem('cdp_inject_count', String(count));

  var host = document.createElement('div');
  host.id = 'cdp-demo-panel';
  host.style.cssText = [
    'position:fixed', 'right:16px', 'bottom:16px', 'z-index:2147483647',
    'width:250px', 'font:12px/1.6 -apple-system,"Segoe UI",sans-serif'
  ].join(';');

  var root = host.attachShadow({ mode: 'open' });
  root.innerHTML = [
    '<style>',
    '  .box{background:rgba(24,26,32,.94);color:#e8eaf0;border-radius:10px;',
    '       box-shadow:0 8px 28px rgba(0,0,0,.35);padding:10px 12px;border:1px solid rgba(255,255,255,.08)}',
    '  .hd{display:flex;align-items:center;gap:6px;margin-bottom:6px;font-weight:600}',
    '  .dot{width:8px;height:8px;border-radius:50%;background:#3ddc84;box-shadow:0 0 8px #3ddc84}',
    '  .row{display:flex;justify-content:space-between;gap:10px;opacity:.9}',
    '  .row .v{opacity:.75;text-align:right;word-break:break-all}',
    '  .tip{margin-top:6px;font-size:11px;opacity:.5}',
    '</style>',
    '<div class="box">',
    '  <div class="hd"><span class="dot"></span><span>CDP 注入演示</span></div>',
    '  <div class="row"><span>标题</span><span class="v" id="t">—</span></div>',
    '  <div class="row"><span>停留</span><span class="v" id="u">0s</span></div>',
    '  <div class="row"><span>video</span><span class="v" id="v">0</span></div>',
    '  <div class="row"><span>iframe</span><span class="v" id="f">0</span></div>',
    '  <div class="row"><span>本标签第</span><span class="v" id="c">1</span></div>',
    '  <div class="tip">这条面板是注入进去的，刷新后会自动回来</div>',
    '</div>'
  ].join('');

  function update() {
    var el = function (id) { return root.getElementById(id); };
    el('t').textContent = (document.title || '').slice(0, 18) || '(无标题)';
    el('u').textContent = Math.round((Date.now() - started) / 1000) + 's';
    el('v').textContent = String(document.querySelectorAll('video').length);
    el('f').textContent = String(document.querySelectorAll('iframe').length);
    el('c').textContent = String(count);
  }

  update();
  var timer = setInterval(update, 1000);

  // 页面卸载时收摊，避免计时器泄漏
  window.addEventListener('pagehide', function () {
    clearInterval(timer);
    window.__INJECTED_PANEL__ = null;
  });

  window.__INJECTED_PANEL__ = { update: update, host: host };

  (document.body || document.documentElement).appendChild(host);
})();
