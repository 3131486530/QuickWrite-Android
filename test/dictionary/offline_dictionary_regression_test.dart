// 离线词典防回归测试：把 v19～v28 的历史修复项固化成可执行断言。
//
// 背景：v19/v22 的 `_fixPos` 在 v26 重构中静默消失，说明「只写报告」防不住覆盖。
// 本文件与 regression_cases.tsv 同源，改引擎后只要有一条不绿，就是历史修复被破坏。
// 修复项清单见同目录 regression_cases.tsv 的分段注释。

import 'package:flutter_test/flutter_test.dart';
import 'package:quick_write/core/services/dictionary/offline_dictionary.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一条断言：原文 / 必须出现 / 不得出现 / 来源版本
class RegressionCase {
  const RegressionCase(this.source, this.must, this.never, this.origin);

  final String source;
  final String must;
  final String never;
  final String origin;
}

const List<RegressionCase> regressionCases = <RegressionCase>[
  RegressionCase('言われてみれば、その通りだね。', '这么说来', '被说的话', 'v44'),
  RegressionCase('それなのに、湯は直った。', '尽管如此', '那，却', 'v44'),
  RegressionCase('夜のうちに、降りはじめたらしい。窪地の縁の岩にも、涼み場にも、棚の屋根にも、ふんわり積もっている。', '夜晚的期间', '夜晚的我家', 'v44'),
  RegressionCase('でも、そのおかげで、湯の温度がよく分かる。', '多亏', '在多亏', 'v44'),
  RegressionCase('曲がった腰のせいで、下げる前からほとんど下がっているんだけどね。', '腰的因为', '在转弯的腰的因为', 'v44'),
  RegressionCase('カピバラの顔って、風呂に入るためにできているのかもしれないなぁ。', '也许', '的不能', 'v44'),
  RegressionCase('前の名前を言おうとして、僕はやめた。あの名前は、機械室に置いてきた気がするんだ。', '感觉', '气做', 'v44'),
  RegressionCase('鳥居の前で、担ぎ手たちが足を止める。', '抬轿人', '扛的手', 'v43'),
  RegressionCase('浩一と同い年のスーパースターだ。', '同岁', '同年', 'v43'),
  RegressionCase('それと共に、日の暮れが早くなってきているようだ。', '黄昏', '日暮被', 'v43'),
  RegressionCase('もちろん、これだけで不適切な発言を完全に防げるわけではないため、配信の遅延や運営側の確認なども必要になる。', '运营', '运営', 'v43'),
  RegressionCase('「以上で、社内限定の研修配信を終了します。', '直播', '分发的信', 'v43'),
  RegressionCase('トーマスは拳を収めた。', '收起', '拳収', 'v43'),
  RegressionCase('猪は、鼻を鳴らした。そんなこと、と言われちゃった。', '被说', '那种事情，说了', 'v36'),
  RegressionCase('でも、前に言われたことを思い出した。歩き回っているのと、役に立っているのは別のことなんだって。', '走来走去', '旋转', 'v36'),
  RegressionCase('「いいね。かけ湯も、そこでできるよ」', '冲身热水', '施加', 'v36'),
  RegressionCase('熱さに耐えられなくなって、僕は底を蹴った。', '忍不住', '被忍耐', 'v36'),
  RegressionCase('金色の目が、湯につかった僕を見下ろしている。口の端から、白い牙がのぞいていた。', '露', '的在', 'v37'),
  RegressionCase('土は柔らかいけど、木の根がじゃまをする。根は齧かじって、石は鼻でころころ転がした。', '滚', '时候时候', 'v37'),
  RegressionCase('チヨが、耳を強くつついた。', '戳', '一边在', 'v37'),
  RegressionCase('2頭の間の雪が踏まれてきしんだ。', '被踩', '雪踏。', 'v37'),
  RegressionCase('牙猪きばいのししが、うり坊を連れてきていた。5頭いる。縞模様しまもようの小さいのが、親の後ろに1列にちょこちょこ並んでいた。', '小野猪', '卖和尚', 'v37'),
  RegressionCase('そして、長い長い息を吐いた。', '了', '很吐', 'v19'),
  RegressionCase('今日はよく休んだ。', '', '很休息', 'v19'),
  RegressionCase('転んだ拍子に、手をついた。', '', '很摔', 'v19'),
  RegressionCase('昨日は雨だった。', '', '很雨', 'v19'),
  RegressionCase('草の先には、白い霜がついていた。', '着', '关于在', 'v19'),
  RegressionCase('彼は背中を向けている。', '', '背在', 'v19'),
  RegressionCase('私には分からない。', '我', '关于在', 'v19'),
  RegressionCase('ここでは泳げない。', '', '关于在', 'v19'),
  RegressionCase('起き上がろうとして、また倒れた。', '想', '', 'v19'),
  RegressionCase('岩亀までが動いた。', '连', '', 'v19'),
  RegressionCase('思ったのは、それだけだ。', '', '吗', 'v19'),
  RegressionCase('先生に褒められた。', '被', '', 'v19'),
  RegressionCase('子供を泣かせた。', '让', '', 'v19'),
  RegressionCase('なんだか、地面がやけに近いんだ。', '总觉得;近', '吗', 'v20'),
  RegressionCase('森の主たちを手足のように使う。', '像', '地使用', 'v20'),
  RegressionCase('「死ぬなんて、言わないでください」', '不要', '', 'v20'),
  RegressionCase('ケーキを全部食べてしまった。', '了', '', 'v20'),
  RegressionCase('溶けるだけだからね。', '', '吗', 'v20'),
  RegressionCase('湯の量は、石ひとつで変えられる。', '凭', '关于', 'v21'),
  RegressionCase('ここはどこだ。', '是', '', 'v21'),
  RegressionCase('寒いかな。', '吧', '吗', 'v21'),
  RegressionCase('目が回る。', '头晕', '', 'v21'),
  RegressionCase('線路に上がって、空を見た。', '', '很上', 'v22'),
  RegressionCase('彼は笑って、何も言わなかった。', '', '很笑', 'v22'),
  RegressionCase('機械室の椅子で、少しだけ目を閉じた。', '上', '', 'v22'),
  RegressionCase('これは難しい質問だなぁ。', '是', '', 'v22'),
  RegressionCase('泥鼠が鼻で押して運び', '用鼻', '', 'v22'),
  RegressionCase('どこだか分かって', '', '吗', 'v22'),
  RegressionCase('猪は困った顔で、自分の体を見下ろした。', '带着', '在为难', 'v23'),
  RegressionCase('所長は震える声で言った。', '用', '', 'v23'),
  RegressionCase('長湯はしないで、のぼせる前に上がってね。', '在;之前', '', 'v23'),
  RegressionCase('日なたは駄目だね。', '', '驮眼睛', 'v23'),
  RegressionCase('いちばん浅い所でも溺れちゃう。', '最', '一砰', 'v24'),
  RegressionCase('返事はなかった。', '没有', '', 'v24'),
  RegressionCase('眠れていないんだ。', '不能睡', '正睡', 'v24'),
  RegressionCase('「ばか」', '', '吗', 'v24'),
  RegressionCase('行くなら、来年の春、帰りに寄ればいい。', '的话', '变成去', 'v24'),
  RegressionCase('大聖堂でも、同じ話を聞いた。', '也', '但是', 'v24'),
  RegressionCase('動かなかった。', '', '吗', 'v24'),
  RegressionCase('もう頑張りません。', '不', '了', 'v25'),
  RegressionCase('誰も立たなかった。', '没', '不站', 'v25'),
  RegressionCase('熱いかぁ。', '吗', '', 'v25'),
  RegressionCase('決まりだから。', '', '吗', 'v25'),
  RegressionCase('兎は洗い場で足を流した。', '兔子', '', 'v25'),
  RegressionCase('見張り台の上で見ていた。', '上', '去', 'v26'),
  RegressionCase('走るな。', '别', '', 'v26'),
  RegressionCase('また熊が丸くなった。', '又', '又熊', 'v26'),
  RegressionCase('変わった生き物がいる。', '', '了', 'v26'),
  RegressionCase('人には僕の言葉は通じないみたいだ。', '好像', '', 'v26'),
  RegressionCase('来るはずがない。', '不', '', 'v26'),
  RegressionCase('先生に褒められました。', '被', '', 'v27'),
  RegressionCase('茶色い毛に覆われた短い前足', '覆盖', '', 'v27'),
  RegressionCase('主人と人狼がおられます。', '', '被', 'v27'),
  RegressionCase('今度こそ、伝わったみたいだ。', '好像', '想传', 'v27'),
  RegressionCase('「ここの決まりはあんたが決めてるんでしょ」', '规定', '定下的唉', 'v27'),
  RegressionCase('寒い。', '很冷', '', 'guard'),
  RegressionCase('痛い。', '很痛', '', 'guard'),
  RegressionCase('毎日、兄にいじめられている。', '被', '', 'guard'),
  RegressionCase('これは何か。', '吗', '', 'guard'),
  RegressionCase('雨が降ったら、行かない。', '的话', '', 'guard'),
  RegressionCase('毎日、兄にいじめられている。', '被;欺负', '', 'v28'),
  RegressionCase('眠れていないんだ。', '不能睡', '没在能', 'v28'),
  RegressionCase('兄に笑われた。', '被', '', 'v28'),
  RegressionCase('食べさせられた。', '让;被', '', 'v28'),
  RegressionCase('財布を入れた。', '放', '被', 'v28g'),
  RegressionCase('店が売れた。', '畅销', '被', 'v28g'),
  RegressionCase('結構まずい事態である。', '不妙', '难吃', 'v29'),
  RegressionCase('此畜生！！！', '混蛋', '畜生', 'v29'),
  RegressionCase('これは問題である。', '这是问题', '问题是', 'v29'),
  RegressionCase('こんな感じのルナティックさなので、お昼ご飯はないというわけだ。', '疯狂', 'ルナテ', 'v29'),
  RegressionCase('くそ。', '可恶', '', 'v29'),
  RegressionCase('全力で逃げる。', '用全力', '', 'v29g'),
  RegressionCase('あの顔色はかなり疲れている顔である', '相当;颜色', '吐', 'v30'),
  RegressionCase('彼はかなり怒っている', '相当;生气', '吐', 'v30'),
  RegressionCase('昨日は本当にやばかった', '糟糕', '笨蛋', 'v30'),
  RegressionCase('火入れをした竈の上で鍋を煮る。', '在点火的灶上煮锅', '煮点火的灶上;在点火的灶煮锅', 'v31'),
  RegressionCase('茶色い毛に覆われた短い前足で地面を掘る。', '用被茶色的毛覆盖的短的前脚挖地面', '在被茶色的毛覆盖的短的前脚', 'v31'),
  RegressionCase('妹が作った甘い菓子を全部食べた。', '妹妹做的甜的点心', '妹妹吃了做的甜的点心', 'v31'),
  RegressionCase('壁に掛けられた古い絵を見上げた。', '在墙上挂', '仰望了被挂在墙上;被挂上的旧的画仰望', 'v31'),
  RegressionCase('見張り台の上で見ていた。', '在瞭望台上', '在瞭望台正看着', 'v31'),
  RegressionCase('村人の子供になった俺。', '变成村民', '小孩变成的我', 'v32'),
  RegressionCase('農家の息子に転生した俺の記録。', '转生为', '的转生我', 'v32'),
  RegressionCase('兄は医者になった。', '变成了医生', '变的医生', 'v32'),
  RegressionCase('彼は東京に住んでいる学生だ。', '在东京', '居住着东京', 'v32'),
  RegressionCase('早くいかないと怒られるからね。', '不早的话', '不早，就', 'v33'),
  RegressionCase('彼は歩きながらスマホを見ている。', '走着', '同时', 'v33'),
  RegressionCase('そう考えながら俺はその場に腰を下ろした。', '思考着', '同时', 'v33'),
  RegressionCase('時間がないので急ごう。', '所以', '', 'v33'),
  // v34：句末语气复合词（はずだ／わけだ／かもしれない）必须前置，不能留在谓语后
  RegressionCase('来るはずだ。', '应该来', '来应该', 'v34'),
  RegressionCase('泣くわけだ。', '当然哭', '哭当然', 'v34'),
  RegressionCase('来るかもしれない。', '也许来', '来的如果不能', 'v34'),
  // v34：土地被误标 adv 后吞掉定语，「暖かい土地」退化成「土地」
  RegressionCase('鳥って、寒くなると暖かい土地へ渡るものじゃなかったっけ。', '暖和的土地', '就土地度过', 'v34'),
  RegressionCase('群れで動くのよ。ひとりだとすぐ食べられるから', '马上被吃', '。马上吃', 'v35'),
  RegressionCase('長いこと考えてから、彼女は1行だけ書いた。', '之后', '事情，所以', 'v35'),
  RegressionCase('彼女はその場に座りこんだ。', '一屁股坐下', '这样的坐下', 'v35'),
  RegressionCase('雪の山が目に見えて減っていく。', '眼看着', '看得见了', 'v35'),
  RegressionCase('「……これ、全部ガチのやつじゃないか。', '认真的', '加奇', 'v38'),
  RegressionCase('オーク肉とネギが交互に合わさった焼き串。', '葱', '内吉', 'v38'),
  RegressionCase('同じ基礎ゼミだろ！', '研讨课', '泽米', 'v38'),
  RegressionCase('そこには、人間たちが想像すらしていなかった高度な知性と有機インフラが構築された「タコ文明」の最高議事堂が存在した。', '章鱼', '塔科', 'v38'),
  RegressionCase('探索者の世界において、ソロで活動する者はいないわけではないが、全体から見れば少数派だ。', '单人', '索罗', 'v38'),
  RegressionCase('「……その分析データは、本艦のラボでも確認した」 護は奥歯を噛み締めながら、スコッチネルのケースを一瞥した。', '实验室', '拉波', 'v38'),

  RegressionCase('「竜の寝湯ねゆよ！　入った魔物は、骨まで煮えるって言われてるの！」', '浴池', '卧汤', 'v39'),
  RegressionCase('「何を見ておる」', '看了什么', '，在', 'v39'),
  RegressionCase('「これ、取ってもいい？」', '拿', '拿取', 'v39'),
  RegressionCase('「グモだ。名は」', '蜘蛛', '', 'v39'),
  RegressionCase('ハートをクリックで、簡単に応援の気持ちを伝えられます。（ログインが必要です）', '爱心', '心脏', 'v39'),
  RegressionCase('同じ夜、オルト村の見張り台にホルン所長が立っていた。', '霍恩', '号角', 'v39'),
  RegressionCase('ミルテは震える手で腰の帳面を開いた。', '账本', '帐面', 'v39'),
  RegressionCase('「狼のガキか」', '小鬼', '加基', 'v39'),
  RegressionCase('死ぬ覚悟で来た場所に、先客が鼻歌まじりで入っていたんだもの。', '先来的客人', '尖上', 'v39'),
  RegressionCase('ホルンは手すりを握りしめた。', '扶手', '号角', 'v39'),
  RegressionCase('『ぬくの湯の聖獣について』', '关于热水的圣兽', '圣兽关于', 'v39'),
  RegressionCase('「心得た」', '明白', '心得', 'v40'),
  RegressionCase('「礼儀正しい狼だったね」', '有礼貌', '正确礼仪', 'v40'),
  RegressionCase('「きもちいい」', '舒服', '', 'v40'),
  RegressionCase('水の筋を見に行く。', '水流', '水的筋', 'v40'),
  RegressionCase('握りこぶしくらいの大きさで、皮がごつごつしている。', '粗糙', '皮着', 'v40'),
  RegressionCase('「あんたに貢ぎ物を持ってきたのよ」', '贡品', '貢东西', 'v40'),
  RegressionCase('頭の上で、チヨが囁ささやいた。', '低声说', '烤了', 'v40'),
  RegressionCase('「明かり？」', '灯光', '明借', 'v40'),
  RegressionCase('「ないよ。家賃はいらないからね」', '房租', '', 'v40'),
  RegressionCase('「あたりまえでしょ」', '当然', '周围前', 'v40'),
  RegressionCase('「返事は、まだか」', '回复', '回覆', 'v40'),
  RegressionCase('そのころ主は湯の中であくびをしていた。', '哈欠', '', 'v40'),
  RegressionCase('「大げさだなぁ」', '夸张', '', 'v40'),
  RegressionCase('「気がついたら、ひとりだったよ」', '回过神来', '', 'v40'),
  RegressionCase('僕は、返す言葉がなかった。', '无言以对', '归还的话语', 'v40'),
  RegressionCase('「変わってないね」', '没变', '不改变', 'v40'),
  RegressionCase('湯の中がだんだん埋まっていく。', '被淹没', '热水里渐渐埋。', 'v41'),
  RegressionCase('「3日3晩、雪を運ぶのか」', '三天三夜', '3日3晩', 'v41'),
  RegressionCase('黄ばんだ頁ページを何枚もめくる。やがて、1か所で指が止まった。', '泛黄;书页', '页页面;黄砰', 'v41'),
  RegressionCase('「人を癒やし、魔を鎮め、争いを好まぬ獣。古い書に、呼び名があったはずだ」', '不喜欢', '纷争好野兽', 'v41'),
  RegressionCase('その写しは夜のうちに塔を出ていった。', '抄本', '那抄写', 'v41'),
  RegressionCase('誰も、喋しゃべらない。湯気と雪だけが、ゆっくり動いていた。', '不说话', '做的喋', 'v41'),
  RegressionCase('僕は、入口の岩の横に石を並べて囲いを作った。', '围栏', '石头囲', 'v41'),
  RegressionCase('「眠れば、群れを狙われる」', '被盯上', '被瞄准', 'v41'),
  RegressionCase('湯が毛の奥まで染みこんで、冷え切っていた体がほどけていった。目と鼻と耳だけを水面に出すと、ちょうど楽な姿勢になる。', '渗进', '都在染', 'v41'),
  RegressionCase('後ろ足から、ゆっくり体を沈める。', '身体沉', '身体沈', 'v41'),
  RegressionCase('ところが角狼は泥鼠の前で足を止めた。何か言葉を交わし、湯を浴び、最後には深く頭を垂れて去っていった。', '交换', '交我', 'v41'),
  RegressionCase('母狐は、子どもの隣に体を沈めた。', '身体沉', '身体沈', 'v41'),
  RegressionCase('僕はまだ岩の上で、狼の毛皮に埋まっていた。何もしていない。口を動かしただけなんだ。', '埋着', '着着;毛皮在', 'v41'),
  RegressionCase('3頭まとめて、雪の山に突っこんだ。', '钻进', '雪的山突。', 'v41'),
  RegressionCase('前足が、勝手に堰のほうへ向きかける。それを、湯の中でそっと引っこめた。', '收回', '悄悄引。', 'v41'),
  RegressionCase('冬の熊は村では「穴持たず」と呼ぶ。出たら、戸を閉めて春まで山に入るなと言われていた。', '无穴熊', '穴持', 'v41'),
  RegressionCase('俺にとっては、かけがえのない思い出だった。', '无可替代', '挂上', 'v45'),
  RegressionCase('返済額は先月から一円も減っていない。', '还款额;上个月', '前面月亮', 'v45'),
  RegressionCase('狙撃班の同時射撃も、破砕班の機動性も文句なしだ。', '无可挑剔', '怨言没有', 'v45'),
  RegressionCase('大和重工は探索者向けの製品を手広く展開している。', '广泛地', '宽的手', 'v45'),
  RegressionCase('ご安心ください。', '请放心', '安心请', 'v45'),
  RegressionCase('俺は何度も死にかけた。', '濒死', '几次死了', 'v45'),
  RegressionCase('俺は行商人のおっさんからナイフを受け取った。', '大叔', '什么的', 'v45'),
  RegressionCase('背後の変異スケルトンがテコ棒を引き絞った。', '骷髅', '斯凯鲁特恩', 'v45'),
  RegressionCase('角狼はまばたきもしない。', '不眨眼', '眨眼如果', 'v45'),
  RegressionCase('それから、いっせいに沢へ駆け出していった。', '一齐', '在，向溪流', 'v45'),
  RegressionCase('上着を脱いで椅子にかけた。', '挂上', '浇', 'v45'),
  RegressionCase('森を抜けると、岩に囲まれた窪地があった。', '有', '岩石有', 'v45'),
  RegressionCase('泥鼠が満足そうに鳴く。', '叫', '响', 'v46'),
  RegressionCase('いちばん年かさの老人が白いひげをなでた。', '抚摸', '变成的', 'v46'),
  RegressionCase('聞き覚えがあったんだ。', '耳熟', '记住听', 'v46'),
  RegressionCase('その音にそっくりだった。', '一模一样', '反复', 'v46'),
  RegressionCase('今度こそ仕留めるために。', '了结', '收尾', 'v46'),
  RegressionCase('風通しが悪く、人通りも少ないこの部屋は秘め事に丁度いい。', '行人往来', '好秘事情人', 'v46'),
  RegressionCase('拳の応酬はどんどん速度を増す。', '交锋', '応酬', 'v46'),
  RegressionCase('梓が指さしたポスターには、テレビでよく見かける芸能人が写っていた。', '映出', '写着', 'v46'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final OfflineDictionaryService dictionary = OfflineDictionaryService.instance;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await dictionary.ensureLoaded();
  });

  group('历史修复回归（v19～v28）', () {
    for (final RegressionCase c in regressionCases) {
      test('[${c.origin}] ${c.source}', () {
        final String out = dictionary.translate(c.source);
        for (final String token in c.must.split(';')) {
          if (token.isEmpty) continue;
          expect(out, contains(token), reason: '译文缺少「\$token」（来源 \${c.origin}）：\$out');
        }
        for (final String token in c.never.split(';')) {
          if (token.isEmpty) continue;
          expect(out, isNot(contains(token)), reason: '译文出现「\$token」（来源 \${c.origin}）：\$out');
        }
      });
    }
  });

  test('seedVersion 不得回退（当前 24 起）', () {
    expect(OfflineDictionaryService.seedVersion, greaterThanOrEqualTo(37));
  });

  test('终稿护栏 _finalPolish 仍在生效（可能形＋否定）', () {
    expect(dictionary.translate('眠れていないんだ。'), isNot(contains('没在能')));
  });

  test('内置词表条数不得回退（v46 起 16740 条）', () {
    final DictionaryParseResult builtin =
        OfflineDictionaryService.parse(OfflineDictionaryService.seedText);
    expect(builtin.entryCount, greaterThanOrEqualTo(16740));
  });

  test('内置词表随版本升级，不会被旧落盘文本永久占位', () async {
    // 旧版没有 dictionary.userEdited 标记，落盘的内置词表会被误判成
    // 「用户自己改过的」而永不升级——线上表现就是词条数长期停在同一个数。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'dictionary.text': '狼\t狼\tn\n',
      'dictionary.seedVersion': 1,
    });
    dictionary.resetForTest();
    await dictionary.ensureLoaded();
    expect(dictionary.entryCount, greaterThan(16000),
        reason: '内置词表升级失败，词条数仍是旧的少量条目');
    expect(dictionary.translate('返済額は先月から一円も減っていない。'), contains('还款额'));
  });
}
