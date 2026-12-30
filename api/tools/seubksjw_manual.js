function scheduleHtmlParser() {
  // 配置常量
  const CONFIG = {
    APP_BASE: 'https://ehall.seu.edu.cn/jwapp/sys/bykb',
    CURRENT_TERM_API: '/modules/jshkcb/dqxnxq.do',
    TERM_LIST_API: '/modules/jshkcb/xnxqcx.do',
    SCHEDULE_API: '/modules/xskcb/cxxszhxqkb.do',
    CURRENT_WEEK_API: '/modules/jshkcb/dqzc.do',
    SEMESTER_CALENDAR_API: '/modules/xskcb/cxxljc.do',
  };

  const buildUrl = (path) => {
    if (typeof WIS_EMAP_SERV !== 'undefined' && WIS_EMAP_SERV.getAbsPath) {
      return WIS_EMAP_SERV.getAbsPath(path);
    }
    return `${CONFIG.APP_BASE}${path}`;
  };

  const encodeParams = (params = {}) => {
    return Object.keys(params)
      .map(key => `${encodeURIComponent(key)}=${encodeURIComponent(params[key])}`)
      .join('&');
  };

  // 同步请求，优先使用页面自己的 EMAP Ajax 封装
  const syncRequest = (path, params = {}) => {
    const url = buildUrl(path);

    if (typeof BH_UTILS !== 'undefined' && BH_UTILS.doSyncAjax) {
      const response = BH_UTILS.doSyncAjax(url, params);
      return typeof response === 'string' ? JSON.parse(response) : response;
    }

    const xhr = new XMLHttpRequest();
    xhr.open('POST', url, false); // 保持同步模式
    xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
    xhr.setRequestHeader('Accept', 'application/json, text/javascript, */*; q=0.01');
    xhr.send(encodeParams(params));
    if (xhr.status !== 200) {
      throw new Error(`HTTP Error: ${xhr.status}`);
    }
    return JSON.parse(xhr.responseText);
  };

  const extractRows = (data, tableName) => {
    return data?.datas?.[tableName]?.rows || [];
  };

  const getJqxSelectedItem = (elementId) => {
    try {
      if (typeof $ === 'undefined' || !$(elementId).jqxDropDownList) return null;
      return $(elementId).jqxDropDownList('getSelectedItem');
    } catch (error) {
      return null;
    }
  };

  // 优先使用页面“更改学年学期”中已经选定的学期。
  const getSelectedTermFromDom = () => {
    const injectedTerm = window.__course_import_selected_term__;
    if (injectedTerm?.dm || injectedTerm?.DM) {
      return {
        DM: injectedTerm.dm || injectedTerm.DM,
        MC: injectedTerm.name || injectedTerm.MC || '',
        semester_start_monday:
          injectedTerm.semester_start_monday || injectedTerm.semesterStartMonday || null,
      };
    }

    const termEl = document.querySelector('#dqxnxq2');
    const selectedItem = getJqxSelectedItem('#dqxnxq2');
    const termCode =
      selectedItem?.value ||
      selectedItem?.originalItem?.DM ||
      termEl?.getAttribute('value') ||
      termEl?.value ||
      '';
    const termName =
      selectedItem?.label ||
      selectedItem?.originalItem?.MC ||
      termEl?.textContent?.trim() ||
      '';

    if (!termCode && !termName) return null;
    return { DM: termCode, MC: termName };
  };

  const fetchTermList = () => {
    const termListData = syncRequest(CONFIG.TERM_LIST_API, { '*order': '-DM' });
    return extractRows(termListData, 'xnxqcx');
  };

  // 当前学期必须来自教务接口，页面所选项可能是历史学期。
  const fetchCurrentTerm = () => {
    try {
      return extractRows(syncRequest(CONFIG.CURRENT_TERM_API), 'dqxnxq')[0];
    } catch (_) {
      return null;
    }
  };

  const fetchTerm = (active) => {
    const selected = getSelectedTermFromDom();
    if (!selected) return active;
    if (selected.DM && selected.MC) return selected;
    const matched = fetchTermList().find(term =>
      selected.DM ? term.DM === selected.DM : term.MC === selected.MC
    );
    if (!matched) throw new Error('无法匹配所选学期');
    return matched;
  };

  // 获取原始课表数据
  const fetchSchedule = (termCode) => {
    const data = syncRequest(CONFIG.SCHEDULE_API, {
      '*order': '+KSJC,+JSJC',
      XNXQDM: termCode,
    });
    const table = data?.datas?.cxxszhxqkb;
    if (data?.success === false || table?.success === false ||
        !Array.isArray(table?.rows) ||
        (table.rows.length === 0 && Number(table.totalSize) > 0)) {
      throw new Error('课表接口返回异常');
    }
    return table.rows;
  };

  const parseTermCode = (termCode) => {
    const match = String(termCode || '').match(/^(\d{4}-\d{4})-(.+)$/);
    if (!match) return null;
    return { XN: match[1], XQ: match[2] };
  };

  const normalizeDateString = (value) => {
    const match = String(value || '').match(/\d{4}-\d{1,2}-\d{1,2}/);
    if (!match) return null;

    const [year, month, day] = match[0].split('-');
    return `${year}-${month.padStart(2, '0')}-${day.padStart(2, '0')}`;
  };

  const fetchSemesterStartMonday = (termCode) => {
    const termParts = parseTermCode(termCode);
    if (!termParts) return null;

    try {
      const data = syncRequest(CONFIG.SEMESTER_CALENDAR_API, termParts);
      const rows = extractRows(data, 'cxxljc');
      return normalizeDateString(rows[0]?.XQKSRQ);
    } catch (error) {
      return null;
    }
  };

  // 只用当前学期的当天周次反推开学日，避免在 WebView 中同步遍历全年。
  const inferCurrentMonday = (termCode) => {
    const parts = parseTermCode(termCode);
    if (!parts) return null;
    try {
      const today = new Date(Date.now() + 8 * 3600000);
      const data = syncRequest(CONFIG.CURRENT_WEEK_API, {
        ...parts, RQ: today.toISOString().slice(0, 10),
      });
      const week = Number(extractRows(data, 'dqzc')[0]?.ZC);
      if (!Number.isInteger(week) || week < 1 || week > 53) return null;
      today.setUTCDate(today.getUTCDate() - (today.getUTCDay() + 6) % 7 - (week - 1) * 7);
      return today.toISOString().slice(0, 10);
    } catch (_) {
      return null;
    }
  };

  // 解析周次（优先使用bitmap，回退到文本解析）
  const parseWeeks = (zcmcText, bitMap) => {
    // 方案1：优先使用bitmap（最准确）
    if (typeof bitMap === 'string' && bitMap.length > 0) {
      const weeks = [];
      for (let i = 0; i < bitMap.length; i++) {
        if (bitMap[i] === '1') weeks.push(i + 1);
      }
      if (weeks.length > 0) return weeks;
    }

    // 方案2：解析文本（如"1-8周,9-16周(单)"）
    if (!zcmcText) return [];

    const weekSet = new Set();
    const parts = zcmcText.split(/[，,;；]/);

    parts.forEach(part => {
      const match = part.match(/(\d+)(?:-(\d+))?周?(?:\((单|双)\))?/);
      if (!match) return;

      const start = parseInt(match[1], 10);
      const end = match[2] ? parseInt(match[2], 10) : start;
      const parityFlags = { 单: 1, 双: 2 };
      const parity = parityFlags[match[3]] || 0;

      for (let w = start; w <= end; w++) {
        const isOdd = (w % 2 === 1);
        const shouldInclude =
          parity === 0 ||
          (parity === 1 && isOdd) ||
          (parity === 2 && !isOdd);

        if (shouldInclude) weekSet.add(w);
      }
    });

    return Array.from(weekSet).sort((a, b) => a - b);
  };

  // 转换单条课程数据为目标格式
  const transformCourse = (raw) => {
    const weeks = parseWeeks(raw.ZCMC, raw.SKZC);
    if (weeks.length === 0) return null;

    const weekTime = parseInt(raw.SKXQ, 10);
    const startTime = parseInt(raw.KSJC, 10);
    const endTime = parseInt(raw.JSJC, 10);
    if (!weekTime || !startTime || !endTime || endTime < startTime) return null;

    return {
      name: raw.KCM,
      classroom: raw.JASMC || raw.JASMC_DISPLAY || '',
      class_number: raw.KCH,
      teacher: raw.SKJS,
      test_time: null,
      test_location: null,
      link: null,
      weeks: weeks,
      week_time: weekTime,
      start_time: startTime,
      time_count: endTime - startTime, // 不 +1
      import_type: 1,
      info: raw.ZCMC,
      data: null,
    };
  };

  // 主流程
  try {
    // 步骤1：获取页面当前选择的学期
    const active = fetchCurrentTerm();
    const currentTerm = fetchTerm(active);

    if (!currentTerm?.DM || !currentTerm.MC) {
      throw new Error('无法获取当前学期信息');
    }

    console.log(`已选择学期：${currentTerm.DM} ${currentTerm.MC}`);

    // 步骤2：获取并转换课表数据
    const rawCourses = fetchSchedule(currentTerm.DM);
    const courses = rawCourses
      .map(transformCourse)
      .filter(course => course !== null); // 过滤无有效周次的课程

    if (rawCourses.length && !courses.length) throw new Error('课程解析失败');
    const isCurrent = active?.DM === currentTerm.DM;
    const semesterStartMonday =
      normalizeDateString(currentTerm.semester_start_monday || currentTerm.semesterStartMonday) ||
      fetchSemesterStartMonday(currentTerm.DM) ||
      (isCurrent ? inferCurrentMonday(currentTerm.DM) : null);

    // 步骤3：组装并返回结果
    const result = {
      name: currentTerm.MC,
      courses,
      is_current_term: isCurrent,
    };

    if (semesterStartMonday) {
      result.semester_start_monday = semesterStartMonday;
    }

    return encodeURIComponent(JSON.stringify(result));

  } catch (error) {
    console.error('课表解析失败:', error);
    return encodeURIComponent(JSON.stringify({ error: 'schedule_unavailable' }));
  }
}

scheduleHtmlParser();
