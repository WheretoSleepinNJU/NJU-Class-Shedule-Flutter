const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const scriptPath = path.join(__dirname, '../../api/tools/seubksjw_terms.js');
const script = fs.readFileSync(scriptPath, 'utf8');
const courseParserPath = path.join(__dirname, '../../api/tools/seubksjw_manual.js');
const courseParser = fs.readFileSync(courseParserPath, 'utf8');

test('returns the common manual-term contract with selected semester dates', () => {
  const calls = [];
  const responses = {
    '/modules/jshkcb/dqxnxq.do': {
      datas: {
        dqxnxq: {
          rows: [{ DM: '2025-2026-1', MC: '2025-2026学年第一学期' }],
        },
      },
    },
    '/modules/jshkcb/xnxqcx.do': {
      datas: {
        xnxqcx: {
          rows: [
            { DM: '2025-2026-1', MC: '2025-2026学年第一学期' },
            { DM: '2024-2025-2', MC: '2024-2025学年第二学期' },
          ],
        },
      },
    },
    '/modules/xskcb/cxxljc.do': {
      datas: {
        cxxljc: {
          rows: [{ XQKSRQ: '2025-09-01 00:00:00', ZZC: 20, ZJXZC: 18 }],
        },
      },
    },
  };

  const context = {
    window: {},
    WIS_EMAP_SERV: {
      getAbsPath: path => `https://ehall.seu.edu.cn/jwapp/sys/bykb${path}`,
    },
    BH_UTILS: {
      doSyncAjax: (url, params) => {
        const requestPath = new URL(url).pathname.replace('/jwapp/sys/bykb', '');
        calls.push({ requestPath, params });
        return responses[requestPath];
      },
    },
  };

  const encoded = vm.runInNewContext(script, context);
  const terms = JSON.parse(decodeURIComponent(encoded));

  assert.equal(terms.length, 2);
  assert.deepEqual(terms[0], {
    dm: '2025-2026-1',
    name: '2025-2026学年第一学期',
    xn: '2025-2026',
    xq: '1',
    start: '2025-09-01',
    weeks: 20,
    teachingWeeks: 18,
    selected: true,
  });
  assert.equal(terms[1].selected, false);
  assert.ok(calls.some(call => call.requestPath === '/modules/jshkcb/xnxqcx.do'));
  assert.ok(calls.some(call => call.requestPath === '/modules/xskcb/cxxljc.do'));
});

test('uses the selected manual term when requesting the course schedule', () => {
  const selectedTerm = {
    dm: '2024-2025-2',
    name: '2024-2025学年第二学期',
    semester_start_monday: '2025-02-17',
  };
  const calls = [];
  const responses = {
    '/modules/jshkcb/xnxqcx.do': {
      datas: {
        xnxqcx: {
          rows: [
            { DM: '2025-2026-1', MC: '2025-2026学年第一学期' },
            { DM: selectedTerm.dm, MC: selectedTerm.name },
          ],
        },
      },
    },
    '/modules/xskcb/cxxszhxqkb.do': {
      datas: {
        cxxszhxqkb: {
          rows: [{
            KCM: '数据库原理',
            JASMC: '教室 101',
            KCH: 'CS101',
            SKJS: '教师',
            SKZC: '1111',
            ZCMC: '1-4周',
            SKXQ: '2',
            KSJC: '3',
            JSJC: '5',
          }],
        },
      },
    },
  };
  const context = {
    window: { __course_import_selected_term__: selectedTerm },
    WIS_EMAP_SERV: {
      getAbsPath: path => `https://ehall.seu.edu.cn/jwapp/sys/bykb${path}`,
    },
    BH_UTILS: {
      doSyncAjax: (url, params) => {
        const requestPath = new URL(url).pathname.replace('/jwapp/sys/bykb', '');
        calls.push({ requestPath, params });
        return responses[requestPath];
      },
    },
  };

  const encoded = vm.runInNewContext(courseParser, context);
  const courseTable = JSON.parse(decodeURIComponent(encoded));
  const scheduleCall = calls.find(
    call => call.requestPath === '/modules/xskcb/cxxszhxqkb.do'
  );

  assert.equal(scheduleCall.params.XNXQDM, selectedTerm.dm);
  assert.equal(courseTable.name, selectedTerm.name);
  assert.equal(courseTable.semester_start_monday, selectedTerm.semester_start_monday);
  assert.equal(courseTable.courses.length, 1);
  assert.equal(courseTable.courses[0].name, '数据库原理');
  assert.equal(courseTable.courses[0].time_count, 2);
});

function runPage(schedule, active = '2026-2027-1', label = '历史学期') {
  const calls = [];
  const encoded = vm.runInNewContext(courseParser, {
    window: {},
    document: {querySelector: () => ({textContent: label, getAttribute: () => ''})},
    BH_UTILS: {doSyncAjax(url, params) {
      const key = url.split('/').pop().split('.')[0];
      calls.push({key, params});
      if (key === 'cxxszhxqkb') {
        if (schedule instanceof Error) throw schedule;
        return schedule;
      }
      const rows = {
        xnxqcx: [{DM: '2024-2025-2', MC: '历史学期'}],
        dqxnxq: [{DM: active, MC: '本学期'}],
      }[key] || [];
      return {datas: {[key]: {rows}}};
    }},
  });
  return {result: JSON.parse(decodeURIComponent(encoded)), calls};
}

const empty = {datas: {cxxszhxqkb: {rows: []}}};

test('name-only selection preserves DM and accepts a confirmed empty schedule', () => {
  const {result, calls} = runPage(empty);
  assert.equal(calls.find(c => c.key === 'cxxszhxqkb').params.XNXQDM, '2024-2025-2');
  assert.equal(result.is_current_term, false);
  assert.deepEqual(result.courses, []);
  assert.equal(result.semester_start_monday, undefined);
  assert.equal(calls.filter(c => c.key === 'dqzc').length, 0);
});

test('current term without calendar makes at most one week request', () => {
  const {result, calls} = runPage(empty, '2024-2025-2');
  assert.equal(result.is_current_term, true);
  assert.equal(result.semester_start_monday, undefined);
  assert.equal(calls.filter(c => c.key === 'dqzc').length, 1);
});

test('failed requests, malformed rows and unknown terms cannot create tables', () => {
  for (const data of [new Error('offline'), {}, {...empty, success: false}, {datas: {cxxszhxqkb: {rows: [{}]}}}]) {
    assert.deepEqual(runPage(data).result, {error: 'schedule_unavailable'});
  }
  assert.equal(runPage(empty, undefined, '未知学期').result.error, 'schedule_unavailable');
});

test('legacy platforms keep the original automatic parser', () => {
  const config = require('../../api/schoolList.json').data.find(s => s.manualExtractScript);
  assert.equal(path.basename(config.manualExtractScript), 'seubksjw_manual.js');
  for (const platform of ['Android', 'iOS', 'OHOS']) {
    assert.equal(path.basename(config['extractJSfile' + platform]), 'seubksjw.js');
  }
});
