import 'source_models.dart';

String _narrow(String input) => String.fromCharCodes(
  input.runes.map((c) => c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c),
);

const _digits = '零一二三四五六七八九';
const _numbers = '0-9〇零一二三四五六七八九十百千';

int? _number(String value) {
  if (value.length > 9) return null;
  final parsed = int.tryParse(value);
  if (parsed != null) return parsed;
  if (value.isEmpty || value.contains(RegExp('[0-9]'))) return null;
  final text = value.replaceAll('〇', '零');
  if (!text.contains(RegExp('[十百千]'))) {
    final digits = text.split('').map(_digits.indexOf);
    return digits.contains(-1) ? null : int.tryParse(digits.join());
  }
  int total = 0, previousUnit = 10000;
  int? digit;
  for (final char in text.split('')) {
    final unit = const {'十': 10, '百': 100, '千': 1000}[char];
    if (unit == null) {
      if (digit != null && digit != 0 || !_digits.contains(char)) return null;
      digit = _digits.indexOf(char);
    } else {
      if (unit >= previousUnit ||
          digit == 0 ||
          digit == null && (unit != 10 || total != 0)) {
        return null;
      }
      total += (digit ?? 1) * unit;
      digit = null;
      previousUnit = unit;
    }
  }
  return total + (digit ?? 0);
}

// Common Traditional (and Japanese Shinjitai where distinct) characters found
// in anime titles mapped 1-to-1 to Simplified Chinese so Mainland queries match
// HK/TW-subbed source entries without weakening exact or season checks.
const _tradToSimp = <String, String>{
  '蓮': '莲',
  '進': '进',
  '擊': '击',
  '轉': '转',
  '職': '职',
  '異': '异',
  '戀': '恋',
  '愛': '爱',
  '輝': '辉',
  '滅': '灭',
  '劍': '剑',
  '導': '导',
  '戰': '战',
  '記': '记',
  '語': '语',
  '學': '学',
  '園': '园',
  '龍': '龙',
  '風': '风',
  '雲': '云',
  '雙': '双',
  '夢': '梦',
  '終': '终',
  '續': '续',
  '劇': '剧',
  '場': '场',
  '亞': '亚',
  '爾': '尔',
  '羅': '罗',
  '麗': '丽',
  '萊': '莱',
  '蘭': '兰',
  '藍': '蓝',
  '紅': '红',
  '綠': '绿',
  '銀': '银',
  '鐵': '铁',
  '鋼': '钢',
  '鍊': '炼',
  '術': '术',
  '師': '师',
  '聖': '圣',
  '賢': '贤',
  '騎': '骑',
  '國': '国',
  '傳': '传',
  '說': '说',
  '險': '险',
  '宮': '宫',
  '會': '会',
  '歸': '归',
  '來': '来',
  '時': '时',
  '間': '间',
  '電': '电',
  '腦': '脑',
  '機': '机',
  '動': '动',
  '偵': '侦',
  '殺': '杀',
  '屍': '尸',
  '靈': '灵',
  '獸': '兽',
  '貓': '猫',
  '鳥': '鸟',
  '魚': '鱼',
  '島': '岛',
  '櫻': '樱',
  '華': '华',
  '葉': '叶',
  '陽': '阳',
  '闇': '暗',
  '豬': '猪',
  '頭': '头',
  '鄰': '邻',
  '惡': '恶',
  '線': '线',
  '遊': '游',
  '戲': '戏',
  '銃': '枪',
  '砲': '炮',
  '彈': '弹',
  '裝': '装',
  '艦': '舰',
  '隊': '队',
  '飛': '飞',
  '搖': '摇',
  '營': '营',
  '獨': '独',
  '滾': '滚',
  '藥': '药',
  '飯': '饭',
  '膽': '胆',
  '黨': '党',
  '敗': '败',
  '義': '义',
  '迴': '回',
  '鏈': '链',
  '鋸': '锯',
  '諜': '谍',
  '過': '过',
  '無': '无',
  '恆': '恒',
  '運': '运',
  '門': '门',
  '書': '书',
  '錄': '录',
  '約': '约',
  '籃': '篮',
  '網': '网',
  '飆': '飙',
  '獵': '猎',
  '階': '阶',
  '體': '体',
  '畫': '画',
  '鏢': '镖',
  '霧': '雾',
  '鎮': '镇',
  '賜': '赐',
  '斬': '斩',
  '鬥': '斗',
  '蒼': '苍',
  '絕': '绝',
  '區': '区',
  '壞': '坏',
  '檔': '档',
  '賽': '赛',
  '馬': '马',
  '現': '现',
  '計': '计',
  '萬': '万',
  '與': '与',
  '專': '专',
  '業': '业',
  '絲': '丝',
  '兩': '两',
  '嚴': '严',
  '個': '个',
  '豐': '丰',
  '臨': '临',
  '為': '为',
  '舉': '举',
  '麼': '么',
  '烏': '乌',
  '樂': '乐',
  '習': '习',
  '鄉': '乡',
  '買': '买',
  '亂': '乱',
  '爭': '争',
  '於': '于',
  '虧': '亏',
  '產': '产',
  '親': '亲',
  '億': '亿',
  '僅': '仅',
  '從': '从',
  '倉': '仓',
  '儀': '仪',
  '們': '们',
  '價': '价',
  '眾': '众',
  '優': '优',
  '傷': '伤',
  '倫': '伦',
  '偽': '伪',
  '側': '侧',
  '備': '备',
  '傑': '杰',
  '傘': '伞',
  '傭': '佣',
  '儲': '储',
  '兌': '兑',
  '關': '关',
  '興': '兴',
  '養': '养',
  '內': '内',
  '冊': '册',
  '寫': '写',
  '軍': '军',
  '農': '农',
  '準': '准',
  '涼': '凉',
  '凱': '凯',
  '創': '创',
  '刪': '删',
  '別': '别',
  '製': '制',
  '剛': '刚',
  '剝': '剥',
  '務': '务',
  '勵': '励',
  '勁': '劲',
  '勞': '劳',
  '勢': '势',
  '勳': '勋',
  '醫': '医',
  '協': '协',
  '單': '单',
  '賣': '卖',
  '卻': '却',
  '廠': '厂',
  '壓': '压',
  '厭': '厌',
  '厲': '厉',
  '參': '参',
  '發': '发',
  '變': '变',
  '隻': '只',
  '後': '后',
  '嚇': '吓',
  '嗎': '吗',
  '聽': '听',
  '啟': '启',
  '吳': '吴',
  '週': '周',
  '響': '响',
  '員': '员',
  '問': '问',
  '啞': '哑',
  '喪': '丧',
  '喬': '乔',
  '喚': '唤',
  '團': '团',
  '圍': '围',
  '圖': '图',
  '圓': '圆',
  '執': '执',
  '塊': '块',
  '塗': '涂',
  '塵': '尘',
  '墳': '坟',
  '奪': '夺',
  '獎': '奖',
  '奮': '奋',
  '媽': '妈',
  '婦': '妇',
  '孫': '孙',
  '寧': '宁',
  '實': '实',
  '審': '审',
  '寬': '宽',
  '寵': '宠',
  '寶': '宝',
  '對': '对',
  '尋': '寻',
  '將': '将',
  '層': '层',
  '屬': '属',
  '歲': '岁',
  '崗': '岗',
  '帶': '带',
  '幫': '帮',
  '廣': '广',
  '慶': '庆',
  '廢': '废',
  '開': '开',
  '張': '张',
  '強': '强',
  '當': '当',
  '徹': '彻',
  '懷': '怀',
  '態': '态',
  '總': '总',
  '懸': '悬',
  '憂': '忧',
  '憑': '凭',
  '懶': '懒',
  '戶': '户',
  '擴': '扩',
  '揚': '扬',
  '換': '换',
  '據': '据',
  '損': '损',
  '敵': '敌',
  '斷': '断',
  '顯': '显',
  '暫': '暂',
  '雜': '杂',
  '權': '权',
  '極': '极',
  '構': '构',
  '標': '标',
  '樣': '样',
  '檢': '检',
  '歐': '欧',
  '歷': '历',
  '殘': '残',
  '氣': '气',
  '沒': '没',
  '滿': '满',
  '漁': '渔',
  '溫': '温',
  '淚': '泪',
  '漢': '汉',
  '濃': '浓',
  '熱': '热',
  '燈': '灯',
  '燒': '烧',
  '爺': '爷',
  '牆': '墙',
  '牽': '牵',
  '猶': '犹',
  '獄': '狱',
  '獻': '献',
  '環': '环',
  '療': '疗',
  '瘋': '疯',
  '盡': '尽',
  '盤': '盘',
  '確': '确',
  '離': '离',
  '種': '种',
  '稱': '称',
  '積': '积',
  '稅': '税',
  '穩': '稳',
  '競': '竞',
  '筆': '笔',
  '節': '节',
  '範': '范',
  '築': '筑',
  '簽': '签',
  '簡': '简',
  '糾': '纠',
  '級': '级',
  '紛': '纷',
  '紙': '纸',
  '納': '纳',
  '純': '纯',
  '絡': '络',
  '給': '给',
  '統': '统',
  '繼': '继',
  '編': '编',
  '緣': '缘',
  '緒': '绪',
  '縮': '缩',
  '織': '织',
  '繪': '绘',
  '聯': '联',
  '聲': '声',
  '膠': '胶',
  '艙': '舱',
  '藝': '艺',
  '處': '处',
  '號': '号',
  '蟲': '虫',
  '補': '补',
  '見': '见',
  '規': '规',
  '視': '视',
  '覺': '觉',
  '觀': '观',
  '訂': '订',
  '討': '讨',
  '訊': '讯',
  '設': '设',
  '許': '许',
  '訴': '诉',
  '診': '诊',
  '證': '证',
  '評': '评',
  '詞': '词',
  '試': '试',
  '詩': '诗',
  '話': '话',
  '詳': '详',
  '誤': '误',
  '讀': '读',
  '誰': '谁',
  '課': '课',
  '調': '调',
  '談': '谈',
  '請': '请',
  '論': '论',
  '識': '识',
  '讓': '让',
  '讚': '赞',
  '負': '负',
  '財': '财',
  '責': '责',
  '貨': '货',
  '質': '质',
  '賞': '赏',
  '贏': '赢',
  '跡': '迹',
  '輕': '轻',
  '輪': '轮',
  '輯': '辑',
  '輸': '输',
  '辭': '辞',
  '邊': '边',
  '達': '达',
  '遷': '迁',
  '選': '选',
  '還': '还',
  '遺': '遗',
  '遙': '遥',
  '鄭': '郑',
  '釋': '释',
  '針': '针',
  '釣': '钓',
  '鎖': '锁',
  '鏡': '镜',
  '鐘': '钟',
  '長': '长',
  '閃': '闪',
  '閉': '闭',
  '閱': '阅',
  '隱': '隐',
  '難': '难',
  '韓': '韩',
  '頁': '页',
  '項': '项',
  '順': '顺',
  '須': '须',
  '預': '预',
  '領': '领',
  '題': '题',
  '顏': '颜',
  '願': '愿',
  '類': '类',
  '餘': '余',
  '飾': '饰',
  '館': '馆',
  '驅': '驱',
  '驗': '验',
  '驚': '惊',
  '髮': '发',
  '鬧': '闹',
  '鬱': '郁',
  '鮮': '鲜',
  '點': '点',
  '齊': '齐',
  '齒': '齿',
  '齡': '龄',
};

String _foldHan(String input) =>
    input.split('').map((ch) => _tradToSimp[ch] ?? ch).join();

final _episode = RegExp(
  '^(?:第|episode|ep\\.?|#)?\\s*([$_numbers]+)(?:\\.0+)?\\s*(?:集|话|話|回)?'
  r'(?:\s*[\[【(]?(?:1080p|720p|4k|fhd|hd|bd|高清|超清|蓝光|藍光|完结|完結|end|中字|简中|繁中|简日|繁日|双语|雙語|国语|國語|粤语|粵語|日语|日語|无修|無修|未删减|未刪減|简|繁)[\]】)]?)*$',
  caseSensitive: false,
);

final _titledEpisode = RegExp(
  '^第\\s*([$_numbers]+)(?:\\.0+)?\\s*(?:集|话|話|回)\\s+(.+)\$',
);

final _excludedEpisodeNote = RegExp(
  r'(?:预告|預告|先行|pv|cm|sp|ova|oad|总集|總集|番外|特典|剧场|劇場|op|ed|ncop|nced|[0-9]+\s*[-~～]\s*[0-9]+)',
  caseSensitive: false,
);

/// Never rely on playlist position. Skip recaps, specials, decimal episodes,
/// season/episode pairs, ranges, and ambiguously labelled links.
int? sourceEpisodeNumber(String label) {
  if (label.length > 80) return null;
  final value = _narrow(label).trim();
  final match = _episode.firstMatch(value);
  if (match != null) {
    final number = _number(match.group(1)!);
    return number != null && number > 0 && number < 100000 ? number : null;
  }
  final titled = _titledEpisode.firstMatch(value);
  if (titled == null) return null;
  final suffix = titled.group(2)!.trim();
  if (suffix.isEmpty ||
      suffix.length > 32 ||
      _excludedEpisodeNote.hasMatch(suffix)) {
    return null;
  }
  final number = _number(titled.group(1)!);
  return number != null && number > 0 && number < 100000 ? number : null;
}

final _season = RegExp(
  '第\\s*([$_numbers]+)\\s*[季期]|'
  r'\bseason\s*([0-9]+)\b|\b([0-9]+)(?:st|nd|rd|th)\s*season\b|\bs([0-9]+)\b',
  caseSensitive: false,
);

String _title(String input) {
  final title = _foldHan(_narrow(input).toLowerCase().trim());
  return title
      // Multi-mark suffixes can distinguish sequels (e.g. "K-ON!!").
      .replaceAllMapped(RegExp(r'[!?]+'), (m) => m[0]!.length == 1 ? '' : m[0]!)
      .replaceAllMapped(_season, (match) {
        final digits =
            match.group(1) ??
            match.group(2) ??
            match.group(3) ??
            match.group(4)!;
        return 's${_number(digits) ?? digits}';
      })
      .replaceAll(RegExp(r'''[\s·・：:，,、。."'“”‘’/「」『』【】\[\]()~\-—‐_]+'''), '');
}

int? _seasonOf(String title) {
  final m = _season.firstMatch(_narrow(title));
  return m == null
      ? null
      : _number(m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4)!);
}

Iterable<String> _seasonAliases(List<String> titles) {
  if (titles.isEmpty) return const [];
  final seasons = titles.map(_seasonOf).whereType<int>().toSet();
  final primary = _seasonOf(titles.first);
  if (seasons.length > 1 && primary == null) return const [];
  final season = primary ?? seasons.firstOrNull;
  return titles.where((title) => season == null || _seasonOf(title) == season);
}

/// Exact normalized aliases only. In particular, a first-season title from
/// the alias list cannot silently select season one of a multi-season show.
List<SourceHit> matchSourceTitle(List<String> titles, List<SourceHit> hits) {
  final aliases = _seasonAliases(
    titles,
  ).map(_title).where((value) => value.isNotEmpty).toSet();
  final unique = <String, SourceHit>{};
  for (final hit in hits) {
    if (aliases.contains(_title(hit.title))) unique[hit.reference] = hit;
  }
  return unique.values.toList(growable: false);
}

final _decorative = RegExp(r'''[~～:：!！?？·・—‐\-/「」『』【】\[\]()]+''');
final _hasCjk = RegExp(r'[\u3400-\u9fff]');

/// Builds up to 3 bounded search keywords: exact aliases first, then a
/// punctuation-stripped variant (e.g. `CLANNAD AFTER STORY`) and, for long
/// multi-word titles, the leading keyword so strict site search boxes still
/// return candidates for [matchSourceTitle].
List<String> buildSourceQueries(
  List<String> titles, {
  bool removeSpecial = false,
  bool firstWordOnly = false,
}) {
  const limit = 3;
  final queries = <String>[];
  void add(String raw, {bool exact = false}) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Single-character titles are valid. Only suppress one-letter guesses.
    if (cleaned.length < (exact ? 1 : 2) || queries.length >= limit) return;
    if (!queries.any((q) => q.toLowerCase() == cleaned.toLowerCase())) {
      queries.add(cleaned);
    }
  }

  for (final title in titles.take(2)) {
    final stripped = title.replaceAll(_decorative, ' ');
    if (removeSpecial || firstWordOnly) {
      final candidate = firstWordOnly
          ? stripped.trim().split(RegExp(r'\s+')).first
          : stripped;
      add(candidate);
    }
    add(title, exact: true);
  }
  for (final title in titles.take(2)) {
    final stripped = title
        .replaceAll(_decorative, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (stripped != title.trim()) add(stripped);
    final parts = stripped.split(RegExp(r'\s+'));
    if (parts.length >= 2 && stripped.length > 4) {
      final head = parts.first;
      if (head.length >= 2) add(head);
    }
  }
  // Keep existing fallback keywords ahead of extra exact titles. When more than
  // three titles exist, prefer CJK aliases so Mainland sites receive usable
  // names in any spare request slot.
  if (titles.length > 2 && queries.length < limit) {
    final allowed = _seasonAliases(titles).toSet();
    final extras = titles.skip(2).toList();
    final candidates = extras.length > 1
        ? [
            ...extras.where(_hasCjk.hasMatch),
            ...extras.where((t) => !_hasCjk.hasMatch(t)),
          ]
        : extras;
    for (final candidate in candidates) {
      if (queries.length >= limit) break;
      if (allowed.contains(candidate) && _title(candidate).isNotEmpty) {
        add(candidate, exact: true);
      }
    }
  }
  return queries;
}
