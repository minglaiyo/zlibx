/// Search filter constants for book search API
library;

/// Which field a search is scoped to. The book-detail page's
/// author/publisher taps pass one of these so the search is
/// field-scoped instead of a plain full-text query: a plain query
/// matches the name in ANY field (title, other authors, publisher,
/// description), which is why author searches returned books by
/// other authors and publisher searches returned other publishers.
///
/// `null` means an unscoped general search (typed in the box).
enum SearchField { author, publisher }

/// One language entry in the search filter: the API value sent to
/// Z-Library plus its display name in each shipped locale.
///
/// Single source of truth for the language filter (previously two
/// parallel tables: [searchLanguages] with 48 API values and the
/// 34-entry display-name tables in [getLanguageDisplayNames] — 14
/// languages were unreachable in the filter UI because they had no
/// display name; they are now listed with standard translations).
class SearchLanguage {
  /// Value sent to the API (`null` = all languages).
  final String? apiValue;

  /// Display names: Simplified Chinese / Traditional Chinese /
  /// English / Japanese / Korean.
  final String zh;
  final String zhHant;
  final String en;
  final String ja;
  final String ko;

  const SearchLanguage({
    required this.apiValue,
    required this.zh,
    required this.zhHant,
    required this.en,
    required this.ja,
    required this.ko,
  });

  /// Display name for [locale]: zh_Hant (incl. zh_TW / zh_HK / zh_MO)
  /// first, then generic zh, then Japanese / Korean, otherwise
  /// English. (ja/ko columns added 2026-12-11 — those users used to
  /// see the English fallback.)
  String displayName(String locale) {
    final lowerLocale = locale.toLowerCase();
    if (lowerLocale.startsWith('zh_hant') ||
        lowerLocale.startsWith('zh-hant') ||
        lowerLocale == 'zh_tw' ||
        lowerLocale.startsWith('zh_tw') ||
        lowerLocale == 'zh_hk' ||
        lowerLocale.startsWith('zh_hk') ||
        lowerLocale == 'zh_mo') {
      return zhHant;
    }
    if (locale.startsWith('zh')) return zh;
    if (lowerLocale.startsWith('ja')) return ja;
    if (lowerLocale.startsWith('ko')) return ko;
    return en;
  }
}

/// All search languages, in filter-sheet order: the 34 previously
/// displayed languages first (unchanged order), then the 14 that
/// were API-only and never shown in the UI.
const searchLanguageOptions = <String, SearchLanguage>{
  'all': SearchLanguage(
    apiValue: null,
    zh: '所有语言',
    zhHant: '所有語言',
    en: 'All languages',
    ja: 'すべての言語',
    ko: '모든 언어',
  ),
  'chinese': SearchLanguage(
    apiValue: 'chinese',
    zh: '简体中文',
    zhHant: '簡體中文',
    en: 'Chinese (Simplified)',
    ja: '中国語（簡体字）',
    ko: '중국어(간체)',
  ),
  'traditional_chinese': SearchLanguage(
    apiValue: 'traditional chinese',
    zh: '繁体中文',
    zhHant: '繁體中文',
    en: 'Chinese (Traditional)',
    ja: '中国語（繁体字）',
    ko: '중국어(번체)',
  ),
  'english': SearchLanguage(
    apiValue: 'english',
    zh: '英语',
    zhHant: '英語',
    en: 'English',
    ja: '英語',
    ko: '영어',
  ),
  'russian': SearchLanguage(
    apiValue: 'russian',
    zh: '俄语',
    zhHant: '俄語',
    en: 'Russian',
    ja: 'ロシア語',
    ko: '러시아어',
  ),
  'german': SearchLanguage(
    apiValue: 'german',
    zh: '德语',
    zhHant: '德語',
    en: 'German',
    ja: 'ドイツ語',
    ko: '독일어',
  ),
  'spanish': SearchLanguage(
    apiValue: 'spanish',
    zh: '西班牙语',
    zhHant: '西班牙語',
    en: 'Spanish',
    ja: 'スペイン語',
    ko: '스페인어',
  ),
  'french': SearchLanguage(
    apiValue: 'french',
    zh: '法语',
    zhHant: '法語',
    en: 'French',
    ja: 'フランス語',
    ko: '프랑스어',
  ),
  'italian': SearchLanguage(
    apiValue: 'italian',
    zh: '意大利语',
    zhHant: '意大利語',
    en: 'Italian',
    ja: 'イタリア語',
    ko: '이탈리아어',
  ),
  'portuguese': SearchLanguage(
    apiValue: 'portuguese',
    zh: '葡萄牙语',
    zhHant: '葡萄牙語',
    en: 'Portuguese',
    ja: 'ポルトガル語',
    ko: '포르투갈어',
  ),
  'brazilian': SearchLanguage(
    apiValue: 'brazilian',
    zh: '巴西葡萄牙语',
    zhHant: '巴西葡萄牙語',
    en: 'Portuguese (Brazil)',
    ja: 'ポルトガル語（ブラジル）',
    ko: '포르투갈어(브라질)',
  ),
  'japanese': SearchLanguage(
    apiValue: 'japanese',
    zh: '日语',
    zhHant: '日語',
    en: 'Japanese',
    ja: '日本語',
    ko: '일본어',
  ),
  'korean': SearchLanguage(
    apiValue: 'korean',
    zh: '韩语',
    zhHant: '韓語',
    en: 'Korean',
    ja: '韓国語',
    ko: '한국어',
  ),
  'arabic': SearchLanguage(
    apiValue: 'arabic',
    zh: '阿拉伯语',
    zhHant: '阿拉伯語',
    en: 'Arabic',
    ja: 'アラビア語',
    ko: '아랍어',
  ),
  'turkish': SearchLanguage(
    apiValue: 'turkish',
    zh: '土耳其语',
    zhHant: '土耳其語',
    en: 'Turkish',
    ja: 'トルコ語',
    ko: '터키어',
  ),
  'vietnamese': SearchLanguage(
    apiValue: 'vietnamese',
    zh: '越南语',
    zhHant: '越南語',
    en: 'Vietnamese',
    ja: 'ベトナム語',
    ko: '베트남어',
  ),
  'thai': SearchLanguage(
    apiValue: 'thai',
    zh: '泰语',
    zhHant: '泰語',
    en: 'Thai',
    ja: 'タイ語',
    ko: '태국어',
  ),
  'indonesian': SearchLanguage(
    apiValue: 'indonesian',
    zh: '印度尼西亚语',
    zhHant: '印度尼西亞語',
    en: 'Indonesian',
    ja: 'インドネシア語',
    ko: '인도네시아어',
  ),
  'polish': SearchLanguage(
    apiValue: 'polish',
    zh: '波兰语',
    zhHant: '波蘭語',
    en: 'Polish',
    ja: 'ポーランド語',
    ko: '폴란드어',
  ),
  'ukrainian': SearchLanguage(
    apiValue: 'ukrainian',
    zh: '乌克兰语',
    zhHant: '烏克蘭語',
    en: 'Ukrainian',
    ja: 'ウクライナ語',
    ko: '우크라이나어',
  ),
  'dutch': SearchLanguage(
    apiValue: 'dutch',
    zh: '荷兰语',
    zhHant: '荷蘭語',
    en: 'Dutch',
    ja: 'オランダ語',
    ko: '네덜란드어',
  ),
  'swedish': SearchLanguage(
    apiValue: 'swedish',
    zh: '瑞典语',
    zhHant: '瑞典語',
    en: 'Swedish',
    ja: 'スウェーデン語',
    ko: '스웨덴어',
  ),
  'danish': SearchLanguage(
    apiValue: 'danish',
    zh: '丹麦语',
    zhHant: '丹麥語',
    en: 'Danish',
    ja: 'デンマーク語',
    ko: '덴마크어',
  ),
  'norwegian': SearchLanguage(
    apiValue: 'norwegian',
    zh: '挪威语',
    zhHant: '挪威語',
    en: 'Norwegian',
    ja: 'ノルウェー語',
    ko: '노르웨이어',
  ),
  'finnish': SearchLanguage(
    apiValue: 'finnish',
    zh: '芬兰语',
    zhHant: '芬蘭語',
    en: 'Finnish',
    ja: 'フィンランド語',
    ko: '핀란드어',
  ),
  'greek': SearchLanguage(
    apiValue: 'greek',
    zh: '希腊语',
    zhHant: '希臘語',
    en: 'Greek',
    ja: 'ギリシャ語',
    ko: '그리스어',
  ),
  'czech': SearchLanguage(
    apiValue: 'czech',
    zh: '捷克语',
    zhHant: '捷克語',
    en: 'Czech',
    ja: 'チェコ語',
    ko: '체코어',
  ),
  'romanian': SearchLanguage(
    apiValue: 'romanian',
    zh: '罗马尼亚语',
    zhHant: '羅馬尼亞語',
    en: 'Romanian',
    ja: 'ルーマニア語',
    ko: '루마니아어',
  ),
  'hungarian': SearchLanguage(
    apiValue: 'hungarian',
    zh: '匈牙利语',
    zhHant: '匈牙利語',
    en: 'Hungarian',
    ja: 'ハンガリー語',
    ko: '헝가리어',
  ),
  'persian': SearchLanguage(
    apiValue: 'persian',
    zh: '波斯语',
    zhHant: '波斯語',
    en: 'Persian',
    ja: 'ペルシャ語',
    ko: '페르시아어',
  ),
  'hindi': SearchLanguage(
    apiValue: 'hindi',
    zh: '印地语',
    zhHant: '印地語',
    en: 'Hindi',
    ja: 'ヒンディー語',
    ko: '힌디어',
  ),
  'bengali': SearchLanguage(
    apiValue: 'bengali',
    zh: '孟加拉语',
    zhHant: '孟加拉語',
    en: 'Bengali',
    ja: 'ベンガル語',
    ko: '벵골어',
  ),
  'hebrew': SearchLanguage(
    apiValue: 'hebrew',
    zh: '希伯来语',
    zhHant: '希伯來語',
    en: 'Hebrew',
    ja: 'ヘブライ語',
    ko: '히브리어',
  ),
  'latin': SearchLanguage(
    apiValue: 'latin',
    zh: '拉丁语',
    zhHant: '拉丁語',
    en: 'Latin',
    ja: 'ラテン語',
    ko: '라틴어',
  ),
  'bulgarian': SearchLanguage(
    apiValue: 'bulgarian',
    zh: '保加利亚语',
    zhHant: '保加利亞語',
    en: 'Bulgarian',
    ja: 'ブルガリア語',
    ko: '불가리아어',
  ),
  'moldavian': SearchLanguage(
    apiValue: 'moldavian',
    zh: '摩尔多瓦语',
    zhHant: '摩爾多瓦語',
    en: 'Moldavian',
    ja: 'モルドバ語',
    ko: '몰도바어',
  ),
  'serbian': SearchLanguage(
    apiValue: 'serbian',
    zh: '塞尔维亚语',
    zhHant: '塞爾維亞語',
    en: 'Serbian',
    ja: 'セルビア語',
    ko: '세르비아어',
  ),
  'croatian': SearchLanguage(
    apiValue: 'croatian',
    zh: '克罗地亚语',
    zhHant: '克羅地亞語',
    en: 'Croatian',
    ja: 'クロアチア語',
    ko: '크로아티아어',
  ),
  'kazakh': SearchLanguage(
    apiValue: 'kazakh',
    zh: '哈萨克语',
    zhHant: '哈薩克語',
    en: 'Kazakh',
    ja: 'カザフ語',
    ko: '카자흐어',
  ),
  'belarusian': SearchLanguage(
    apiValue: 'belarusian',
    zh: '白俄罗斯语',
    zhHant: '白俄羅斯語',
    en: 'Belarusian',
    ja: 'ベラルーシ語',
    ko: '벨라루스어',
  ),
  'malaysian': SearchLanguage(
    apiValue: 'malaysian',
    zh: '马来语',
    zhHant: '馬來語',
    en: 'Malay',
    ja: 'マレー語',
    ko: '말레이어',
  ),
  'lithuanian': SearchLanguage(
    apiValue: 'lithuanian',
    zh: '立陶宛语',
    zhHant: '立陶宛語',
    en: 'Lithuanian',
    ja: 'リトアニア語',
    ko: '리투아니아어',
  ),
  'catalan': SearchLanguage(
    apiValue: 'catalan',
    zh: '加泰罗尼亚语',
    zhHant: '加泰隆尼亞語',
    en: 'Catalan',
    ja: 'カタルーニャ語',
    ko: '카탈루냐어',
  ),
  'azerbaijani': SearchLanguage(
    apiValue: 'azerbaijani',
    zh: '阿塞拜疆语',
    zhHant: '亞塞拜然語',
    en: 'Azerbaijani',
    ja: 'アゼルバイジャン語',
    ko: '아제르바이잔어',
  ),
  'esperanto': SearchLanguage(
    apiValue: 'esperanto',
    zh: '世界语',
    zhHant: '世界語',
    en: 'Esperanto',
    ja: 'エスペラント',
    ko: '에스페란토',
  ),
  'urdu': SearchLanguage(
    apiValue: 'urdu',
    zh: '乌尔都语',
    zhHant: '烏爾都語',
    en: 'Urdu',
    ja: 'ウルドゥー語',
    ko: '우르두어',
  ),
  'uzbek': SearchLanguage(
    apiValue: 'uzbek',
    zh: '乌兹别克语',
    zhHant: '烏茲別克語',
    en: 'Uzbek',
    ja: 'ウズベク語',
    ko: '우즈베크어',
  ),
  'slovak': SearchLanguage(
    apiValue: 'slovak',
    zh: '斯洛伐克语',
    zhHant: '斯洛伐克語',
    en: 'Slovak',
    ja: 'スロバキア語',
    ko: '슬로바키아어',
  ),
};

/// Language options for book search (API values, derived from
/// [searchLanguageOptions]; `null` = all languages).
final searchLanguages = <String, String?>{
  for (final entry in searchLanguageOptions.entries)
    entry.key: entry.value.apiValue,
};

/// Localized language display names (key: api_value), derived from
/// [searchLanguageOptions].
Map<String, String> getLanguageDisplayNames(String locale) =>
    languageDisplayNamesFor(searchLanguageOptions, locale);

/// Display names for a MERGED language table (plan item 6): the
/// hardcoded table plus server-only codes fetched from
/// `/eapi/info/languages`. A server-only code shows the server's
/// display name in every locale.
Map<String, String> languageDisplayNamesFor(
  Map<String, SearchLanguage> options,
  String locale,
) {
  return {
    for (final entry in options.entries)
      entry.key: entry.value.displayName(locale),
  };
}

/// Sort order options for the general (eapi) search. The values are
/// the site's sort vocabulary, verified against the live eapi:
/// `titleA` is A–Z and `title` is Z–A, `filesize` is biggest-first
/// and `filesizeA` smallest-first, `date` is newest upload first and
/// `year` newest publish year first (site semantics, do not swap).
/// The pairs give the web version's ascending/descending sort
/// capability (Issue #8's sort request).
const searchOrders = {
  'default': null,
  'popular': 'popular',
  'bestmatch': 'bestmatch',
  'titleA': 'titleA',
  'title': 'title',
  'date': 'date',
  'year': 'year',
  'filesize': 'filesize',
  'filesizeA': 'filesizeA',
};

/// Sort order options for full-text search ONLY. The site's
/// `/fulltext` sort has 8 values, the same vocabulary as
/// [searchOrders]; this map exists so the full-text UI can offer its
/// own order list (with the mode's own default) without coupling to
/// the general-search selection. The search screen switches the
/// sheet's sort list (and resets the selection) with the mode.
/// Site semantics, do not swap: `titleA` is A–Z, `title` is Z–A.
const fulltextSearchOrders = {
  'popular': 'popular',
  'bestmatch': 'bestmatch',
  'date': 'date',
  'titleA': 'titleA',
  'title': 'title',
  'year': 'year',
  'filesize': 'filesize',
  'filesizeA': 'filesizeA',
};

/// Localized full-text sort order names.
/// zh-Hant (zh_Hant / zh_TW / zh_HK / zh_MO) — the sort/extension
/// label tables below serve Simplified zh by default; Traditional
/// locales route here so they do not get Simplified text (UI review
/// finding 1).
bool _isZhHantLocale(String locale) {
  final lower = locale.toLowerCase().replaceAll('-', '_');
  return lower.startsWith('zh_hant') ||
      lower == 'zh_tw' ||
      lower.startsWith('zh_tw') ||
      lower == 'zh_hk' ||
      lower.startsWith('zh_hk') ||
      lower == 'zh_mo' ||
      lower.startsWith('zh_mo');
}

Map<String, String> getFulltextOrderDisplayNames(String locale) {
  if (_isZhHantLocale(locale)) {
    return {
      'popular': '最受歡迎',
      'bestmatch': '最佳吻合',
      'date': '最近新增',
      'titleA': '按名稱 (A-Z)',
      'title': '按名稱 (Z-A)',
      'year': '按年份',
      'filesize': '檔案大小↓',
      'filesizeA': '檔案大小↑',
    };
  }
  if (locale.startsWith('zh')) {
    return {
      'popular': '最受欢迎',
      'bestmatch': '最佳吻合',
      'date': '最近添加',
      'titleA': '按名称 (A-Z)',
      'title': '按名称 (Z-A)',
      'year': '按年份',
      'filesize': '文件大小↓',
      'filesizeA': '文件大小↑',
    };
  }
  return {
    'popular': 'Most Popular',
    'bestmatch': 'Best Match',
    'date': 'Recently Added',
    'titleA': 'Title (A-Z)',
    'title': 'Title (Z-A)',
    'year': 'Year',
    'filesize': 'File Size ↓',
    'filesizeA': 'File Size ↑',
  };
}

/// Localized sort order names
Map<String, String> getOrderDisplayNames(String locale) {
  if (_isZhHantLocale(locale)) {
    return {
      'default': '預設順序',
      'popular': '熱度',
      'bestmatch': '匹配度',
      'titleA': '書名 (A-Z)',
      'title': '書名 (Z-A)',
      'date': '上傳日期',
      'year': '出版日期',
      'filesize': '檔案大小↓',
      'filesizeA': '檔案大小↑',
    };
  }
  if (locale.startsWith('zh')) {
    return {
      'default': '默认顺序',
      'popular': '热度',
      'bestmatch': '匹配度',
      'titleA': '书名 (A-Z)',
      'title': '书名 (Z-A)',
      'date': '上传日期',
      'year': '出版日期',
      'filesize': '文件大小↓',
      'filesizeA': '文件大小↑',
    };
  }
  return {
    'default': 'Default',
    'popular': 'Popular',
    'bestmatch': 'Best Match',
    'titleA': 'Title (A-Z)',
    'title': 'Title (Z-A)',
    'date': 'Upload Date',
    'year': 'Publish Year',
    'filesize': 'File Size ↓',
    'filesizeA': 'File Size ↑',
  };
}

/// File extension options
const searchExtensions = {
  'all': null,
  'pdf': 'pdf',
  'epub': 'epub',
  'mobi': 'mobi',
  'txt': 'txt',
  'azw': 'azw',
  'azw3': 'azw3',
};

/// Localized extension names
Map<String, String> getExtensionDisplayNames(String locale) {
  if (locale.startsWith('zh')) {
    return {
      'all': '所有格式',
      'pdf': 'PDF',
      'epub': 'EPUB',
      'mobi': 'MOBI',
      'txt': 'TXT',
      'azw': 'AZW',
      'azw3': 'AZW3',
    };
  }
  return {
    'all': 'All Formats',
    'pdf': 'PDF',
    'epub': 'EPUB',
    'mobi': 'MOBI',
    'txt': 'TXT',
    'azw': 'AZW',
    'azw3': 'AZW3',
  };
}

/// Display names for a MERGED extension table (plan item 6): the
/// hardcoded table plus server-only codes fetched from
/// `/eapi/info/extensions`. A server-only format shows its code
/// uppercased in every locale.
Map<String, String> extensionDisplayNamesFor(
  Map<String, String?> options,
  String locale,
) {
  final names = getExtensionDisplayNames(locale);
  return {
    for (final key in options.keys) key: names[key] ?? key.toUpperCase(),
  };
}
