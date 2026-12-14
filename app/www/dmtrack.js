// OESD DMTrack client-side helpers. Loaded by app.R from www/.
// Expand-in-place child rows, shared by the Summary (store dm) and the AZMP
// Reporting table (store rp). Each store keeps the last detail HTML of every
// open row, so redraws re-open rows at once (no collapse, no jump).
window.dmStores = window.dmStores || {dm: {}, rp: {}};
var DM_CLASS = {dm: 'dm-detail', rp: 'dm-detail rp-detail'};
var DM_EXPAND = {dm: 'expand', rp: 'r_expand'};
var DM_OPENINPUT = {dm: 'open_missions', rp: 'open_products'};
var DM_LOADING = '<div class="sub">Loading...</div>';
function dmWrap(store, key, html){ var d = document.createElement('div'); d.className = DM_CLASS[store];
d.setAttribute('data-key', key); d.setAttribute('data-store', store); d.innerHTML = html; return d; }
function dmSendOpen(store){ Shiny.setInputValue(DM_OPENINPUT[store], Object.keys(window.dmStores[store])); }
function dmChildRows(table, store){
var S = window.dmStores[store];
table.on('click', 'tbody > tr', function(e){
  if ($(e.target).closest('.dm-detail,.cyc,.dm-act,a,button').length) return;
  var row = table.row(this); var d = row.data(); if (!d) return;
  var k = d[0];
  if (row.child.isShown()) {
    row.child.hide(); $(this).removeClass('shown'); delete S[k];
  } else {
    if (S[k] === undefined) S[k] = DM_LOADING;
    row.child(dmWrap(store, k, S[k]), 'dm-child').show(); $(this).addClass('shown');
    Shiny.setInputValue(DM_EXPAND[store], {key: k, nonce: Math.random()}, {priority: 'event'});
  }
  dmSendOpen(store);
});
table.on('draw', function(){
  table.rows({page: 'current'}).every(function(){
    var d = this.data(); if (!d) return;
    if (S[d[0]] !== undefined) {
      this.child(dmWrap(store, d[0], S[d[0]]), 'dm-child').show(); $(this.node()).addClass('shown');
    }
  });
});
}
$(document).on('click', '.cyc', function(e){
e.stopPropagation(); var t = $(this);
if (t.hasClass('busy')) return;   // ignore double-clicks until the server answers
t.addClass('busy');
setTimeout(function(){ t.removeClass('busy'); }, 5000);
Shiny.setInputValue('cycle', {m: t.attr('data-m'), d: t.attr('data-d'), b: t.attr('data-b'),
  s: t.attr('data-s'), nonce: Math.random()}, {priority: 'event'});
});
$(document).on('click', '.dm-act', function(e){
e.preventDefault(); e.stopPropagation(); var t = $(this);
if (t.attr('data-act') === 'biochem') t.prop('disabled', true);
Shiny.setInputValue('act', {act: t.attr('data-act'), m: t.attr('data-m'), d: t.attr('data-d') || '',
  nonce: Math.random()}, {priority: 'event'});
});
$(function(){
Shiny.addCustomMessageHandler('dm_detail', function(msg){
  var S = window.dmStores[msg.store];
  if (S[msg.key] === undefined) return;
  S[msg.key] = msg.html;
  $('.dm-detail').filter(function(){
    return this.getAttribute('data-store') === msg.store && this.getAttribute('data-key') === msg.key;
  }).html(msg.html);
});
Shiny.addCustomMessageHandler('dm_open', function(msg){
  var S = window.dmStores[msg.store];
  if (S[msg.key] === undefined) S[msg.key] = DM_LOADING;
  dmSendOpen(msg.store);
});
Shiny.addCustomMessageHandler('dm_enable', function(msg){
  $('.dm-act[data-act=biochem]').prop('disabled', false);
});
Shiny.addCustomMessageHandler('dm_year_disable', function(msg){
  var s = $('#f_year').data('ionRangeSlider'); if (s) s.update({disable: msg.disable});
});
});
