// Modo demo do Cérebro: dados SIMULADOS (nenhuma sessão real), para mostrar a página sem o motor.
// Abra cerebro.html?demo. Este arquivo é recarregado a cada 0,5 s e recalcula tudo a partir do relógio,
// então a "IA" de demonstração anda sozinha num roteiro de ~2 min que se repete.
(function () {
  const PASSO = 2600; // ms entre passos do roteiro
  const R = [ // [tipo do evento, texto, id do nó, tipo do nó, rótulo, detalhe, edita]
    ['pergunta', 'o endpoint /pedidos está lento, descobre o motivo e corrige'],
    ['contexto', 'carregou CLAUDE.md global (regras)', 'ctx:global', 'contexto', 'CLAUDE.md global', 'contexto'],
    ['memoria', 'recordou armadilhas-sql.md', 'mem:sql', 'memoria', 'armadilhas-sql.md', 'memória'],
    ['pensa', 'Primeiro medir: ver o log de tempo das rotas antes de mexer em código.'],
    ['busca', "'GET /pedidos' em src", 'busca:pedidos', 'busca', "'GET /pedidos'", 'src'],
    ['le', 'pedidos.controller.ts', 'arq:ctrl', 'arquivo', 'pedidos.controller.ts', 'src'],
    ['le', 'pedidos.repo.ts', 'arq:repo', 'arquivo', 'pedidos.repo.ts', 'src'],
    ['pensa', 'O repositório faz uma consulta por item (N+1). Confirmar com o EXPLAIN.'],
    ['executa', 'Rodar EXPLAIN da consulta de pedidos', 'cmd:psql', 'comando', 'psql', 'Bash'],
    ['erro', 'uma ferramenta falhou; vai corrigir e tentar de novo'],
    ['executa', 'Rodar EXPLAIN com a variável de ambiente certa', 'cmd:psql', 'comando', 'psql', 'Bash'],
    ['web', 'docs.postgres.org', 'web:pg', 'web', 'postgresql.org', 'site'],
    ['edita', 'pedidos.repo.ts', 'arq:repo', 'arquivo', 'pedidos.repo.ts', 'src', true],
    ['edita', '20261203_indice_pedidos.sql', 'arq:mig', 'arquivo', '20261203_indice_pedidos.sql', 'migrations', true],
    ['executa', 'Rodar os testes do módulo de pedidos', 'cmd:npm', 'comando', 'npm', 'Bash'],
    ['le', 'pedidos.spec.ts', 'arq:spec', 'arquivo', 'pedidos.spec.ts', 'test'],
    ['edita', 'pedidos.spec.ts', 'arq:spec', 'arquivo', 'pedidos.spec.ts', 'test', true],
    ['executa', 'Rodar os testes de novo', 'cmd:npm', 'comando', 'npm', 'Bash'],
    ['memoria', 'gravou armadilhas-sql.md', 'mem:sql', 'memoria', 'armadilhas-sql.md', 'memória', true],
    ['responde', 'Era N+1 no repositório: troquei por um JOIN e criei um índice. A rota caiu de 2,1 s para 90 ms; testes passando.'],
    ['conclui', 'Corrigido o N+1 de /pedidos (2,1 s → 90 ms), com índice e teste.'],
    ['pergunta', 'agora gera o changelog dessa correção'],
    ['le', 'CHANGELOG.md', 'arq:chg', 'arquivo', 'CHANGELOG.md', 'raiz'],
    ['agente', 'resumir commits da semana', 'agente:explore', 'agente', 'Explore', 'subagente'],
    ['edita', 'CHANGELOG.md', 'arq:chg', 'arquivo', 'CHANGELOG.md', 'raiz', true],
    ['responde', 'Changelog atualizado com a correção de desempenho.'],
  ];
  const agora = Date.now(), L = R.length * PASSO + 20000, fase = agora % L, ini = agora - fase;
  const n = Math.min(R.length, Math.floor(fase / PASSO) + 1);
  const iso = t => { const d = new Date(t), p = v => String(v).padStart(2, '0'); return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`; };
  const eventos = [], nos = {}, uso = []; let ctx = 42000, perg = '';
  for (let i = 0; i < n; i++) {
    const [k, x, id, nk, r, d, ed] = R[i], t = ini + i * PASSO;
    eventos.push({ t: iso(t), k, x, no: id || '' });
    if (k === 'pergunta') perg = x;
    if (id) { const o = nos[id] || (nos[id] = { id, k: nk, r, d, n: 0, e: 0, ini: iso(t), ult: iso(t) }); o.n++; if (ed) o.e++; o.ult = iso(t); }
    if (!['pergunta', 'contexto', 'memoria', 'erro'].includes(k)) { ctx += 1800 + (i * 977) % 2600; uso.push({ t: iso(t), o: 300 + (i * 431) % 1500, c: ctx, r: Math.round(ctx * .93) }); }
  }
  const ultima = iso(ini + (n - 1) * PASSO);
  const hist = [120000, 160000, 210000, 260000, 31000, 38000].concat(uso.map(u => u.c));
  const sessao = { id: 'demo0001', titulo: 'Otimizar API de pedidos', projeto: 'api-pedidos', ultima, modelo: 'claude-opus-5-5', contexto: ctx, pergunta: perg,
                   nos: Object.values(nos), eventos, uso, ctxhist: hist };
  const s2 = { id: 'demo0002', titulo: 'Revisar layout do site', projeto: 'site', ultima: iso(agora - 40000), modelo: 'claude-sonnet-5-5', contexto: 61000, pergunta: 'revisa o CSS do cabeçalho',
               nos: [{ id: 'arq:css', k: 'arquivo', r: 'header.css', d: 'styles', n: 3, e: 1, ini: iso(agora - 300000), ult: iso(agora - 40000) },
                     { id: 'web:local', k: 'web', r: 'localhost', d: 'site', n: 2, e: 0, ini: iso(agora - 200000), ult: iso(agora - 60000) }],
               eventos: [{ t: iso(agora - 300000), k: 'pergunta', x: 'revisa o CSS do cabeçalho', no: '' }, { t: iso(agora - 40000), k: 'edita', x: 'header.css', no: 'arq:css' }],
               uso: [{ t: iso(agora - 40000), o: 900, c: 61000, r: 57000 }], ctxhist: [40000, 61000] };
  const vivo = Math.sin(agora / 9000);
  window.MOTOR = { gerado: iso(agora), eu: 'ESTACAO-01', demo: true, maquinas: [
    { maquina: 'ESTACAO-01', rotulo: 'ESTACAO-01', desc: 'Desktop · i5 · 32 GB', cor: '#58A6FF', online: true, visto: iso(agora), cpu: Math.round(22 + 14 * vivo), ram_usada: 18.4, ram_total: 31.7,
      cerebro: { maquina: 'ESTACAO-01', v: 3, gerado: iso(agora), sessoes: [sessao, s2] } },
    { maquina: 'NOTEBOOK-02', rotulo: 'NOTEBOOK-02', desc: 'Notebook · i7 · 16 GB', cor: '#3FB950', online: false, visto: iso(agora - 3 * 3600e3), cpu: null, ram_usada: null, ram_total: null, cerebro: null }
  ] };
})();
