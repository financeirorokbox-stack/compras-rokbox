/**
 * Compras Rokbox — C2: aviso de pendentes novos por e-mail.
 * De hora em hora, 8h–19h (seg–sáb, horário de Brasília). Sem valores em R$.
 * Fluxo: listar -> enviar e-mail -> (só se enviou) ack/marcar.
 *
 * Script Properties necessárias (Configurações do projeto):
 *   COMPRAS_AVISOS_URL     = https://xqpqweknlafgtvosqxia.supabase.co/functions/v1/compras-avisos
 *   COMPRAS_AVISOS_SECRET  = (o mesmo segredo setado no Supabase, env COMPRAS_AVISOS_SECRET)
 *   COMPRAS_AVISOS_TO      = <e-mail do admin (destinatário dos avisos)>
 *   COMPRAS_APROVACAO_URL  = https://financeirorokbox-stack.github.io/compras-rokbox/aprovacao.html
 *
 * Instalação: rode instalarGatilho() UMA vez (autoriza Gmail + conexão externa).
 */

function avisarPendentes() {
  if (!naJanela_()) return; // fora de 8h–19h seg–sáb: não faz nada

  var props = PropertiesService.getScriptProperties();
  var URL      = props.getProperty('COMPRAS_AVISOS_URL');
  var SECRET   = props.getProperty('COMPRAS_AVISOS_SECRET');
  var TO       = props.getProperty('COMPRAS_AVISOS_TO');
  var APROVACAO= props.getProperty('COMPRAS_APROVACAO_URL') || '';
  if (!URL || !SECRET || !TO) throw new Error('Configure as Script Properties (URL/SECRET/TO).');

  // 1) listar (não marca nada)
  var r = UrlFetchApp.fetch(URL, {
    method: 'post', contentType: 'application/json',
    headers: { 'x-compras-secret': SECRET },
    payload: JSON.stringify({ action: 'listar' }),
    muteHttpExceptions: true,
  });
  if (r.getResponseCode() !== 200) throw new Error('listar falhou: HTTP ' + r.getResponseCode());
  var itens = (JSON.parse(r.getContentText()).itens) || [];
  if (itens.length === 0) return; // nada novo -> nenhum e-mail

  // 2) monta e envia (se o envio lançar, NÃO marca -> tenta na próxima hora)
  var n = itens.length;
  var assunto = 'Compras Rokbox: ' + n + (n === 1 ? ' item para aprovar' : ' itens para aprovar');
  MailApp.sendEmail({ to: TO, subject: assunto, htmlBody: montarCorpo_(itens, APROVACAO) });

  // 3) ack só depois do envio OK, em lotes de 500
  var ids = itens.map(function (i) { return i.id; });
  for (var i = 0; i < ids.length; i += 500) {
    var lote = ids.slice(i, i + 500);
    var a = UrlFetchApp.fetch(URL, {
      method: 'post', contentType: 'application/json',
      headers: { 'x-compras-secret': SECRET },
      payload: JSON.stringify({ action: 'ack', ids: lote }),
      muteHttpExceptions: true,
    });
    if (a.getResponseCode() !== 200) console.error('ack falhou: HTTP ' + a.getResponseCode() + ' ' + a.getContentText());
  }
}

/** 8h–19h, segunda a sábado, horário de Brasília. */
function naJanela_() {
  var tz = 'America/Sao_Paulo';
  var agora = new Date();
  var h = parseInt(Utilities.formatDate(agora, tz, 'H'), 10); // 0..23
  var d = parseInt(Utilities.formatDate(agora, tz, 'u'), 10); // 1=seg .. 7=dom
  return (d >= 1 && d <= 6) && (h >= 8 && h <= 19);
}

/** Corpo HTML agrupado por coleção -> fornecedor. Sem R$. */
function montarCorpo_(itens, aprovacaoUrl) {
  var porCol = {};
  itens.forEach(function (it) {
    var col = it.colecao || '(sem coleção)';
    var forn = it.fornecedor || '(sem fornecedor)';
    porCol[col] = porCol[col] || {};
    (porCol[col][forn] = porCol[col][forn] || []).push(it);
  });

  var n = itens.length;
  var html = '<div style="font-family:Arial,sans-serif;font-size:14px;color:#222">';
  html += '<p>Há <b>' + n + '</b> ' + (n === 1 ? 'item pendente' : 'itens pendentes') + ' de aprovação no Compras Rokbox:</p>';

  Object.keys(porCol).sort().forEach(function (col) {
    html += '<h3 style="margin:16px 0 4px">' + esc_(col) + '</h3>';
    var forns = porCol[col];
    Object.keys(forns).sort().forEach(function (forn) {
      html += '<p style="margin:6px 0 2px"><b>' + esc_(forn) + '</b></p><ul style="margin:0 0 8px">';
      forns[forn].forEach(function (it) {
        var qtd = (it.qtd == null ? '' : it.qtd) + (it.unidade ? (' ' + it.unidade) : '');
        var dl = it.data_limite ? ' — limite ' + formatarData_(it.data_limite) : '';
        var quem = it.quem_pediu ? ' — ' + esc_(it.quem_pediu) : '';
        html += '<li>' + esc_(it.insumo || '') + (it.cor ? (' (' + esc_(it.cor) + ')') : '') +
                ' — ' + esc_(qtd) + dl + quem + '</li>';
      });
      html += '</ul>';
    });
  });

  if (aprovacaoUrl) {
    html += '<p style="margin-top:16px"><a href="' + aprovacaoUrl + '" ' +
            'style="background:#2563eb;color:#fff;padding:10px 16px;border-radius:6px;text-decoration:none">Abrir Aprovação</a></p>';
  }
  html += '<p style="color:#888;font-size:12px;margin-top:16px">MODO TESTE — este aviso traz só quantidades e status, sem valores.</p>';
  html += '</div>';
  return html;
}

function esc_(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;'); }
function formatarData_(iso) { var p = String(iso).split('-'); return p.length === 3 ? p[2] + '/' + p[1] + '/' + p[0] : String(iso); }

/** Rode UMA vez para instalar o gatilho de hora em hora (vai pedir autorização). */
function instalarGatilho() {
  ScriptApp.getProjectTriggers().forEach(function (t) {
    if (t.getHandlerFunction() === 'avisarPendentes') ScriptApp.deleteTrigger(t);
  });
  ScriptApp.newTrigger('avisarPendentes').timeBased().everyHours(1).create();
}
