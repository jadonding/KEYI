//
//  ChecksTyping.swift
//  Product 0–3：拼音中回车、暂存、预览、数字英文并入、句末标点。
//

import Foundation
import KEYITranslationClient
import KeyiIMETranslation

/// 行为 0：拼音中回车只把字母放进句子；带下划线时 Tab、Home、End 和方向键不起作用。
func checkPinyinEnterAndNavigation() {
    section("0 pinyin enter / navigation keys")
    let h = Harness()
    h.confirm("我想买")
    h.typePinyin("ok")
    h.enterWithPinyin()
    expectEqual(h.controller.heldText, "我想买ok", "0: Enter while typing pinyin puts the letters into the sentence")
    expectEqual(h.committed, "", "0: Enter while typing pinyin commits nothing to the app")
    expectEqual(h.stub.count, 0, "0: Enter while typing pinyin requests no translation")
    h.typePinyin("ni")
    expectEqual(h.visible, "我想买okni", "0: marked text is the held sentence plus the pinyin being typed")
    h.typePinyin("")
    expectEqual(h.press(.navigation), .consumed, "0: arrow/Tab/Home/End/PageUp/PageDown/forward-delete do nothing while held")
    expectEqual(h.controller.heldText, "我想买ok", "0: navigation keys leave the held sentence unchanged")
    expect(h.passedKeys.isEmpty && h.committed.isEmpty, "0: navigation keys are not passed to the app")
}

/// 行为 1：确认的汉字留在下划线句里，停手后只更新浮层预览，打字时不显示“翻译中…”。
func checkHoldAndPreview() {
    section("1 hold + preview")
    let h = Harness()
    h.confirm("你好")
    expectEqual(h.committed, "", "1: confirmed Chinese is not committed to the app")
    expectEqual(h.surface.markedText, "你好", "1: confirmed Chinese is shown as marked text")
    expect(h.controller.isHolding, "1: controller reports a held sentence")
    expectEqual(h.stub.count, 0, "1: confirming does not request anything immediately")
    expect(!h.previews.contains { $0.translation == nil && !$0.source.isEmpty }, "1: typing never shows the translating placeholder")
    let quiet = h.controller.currentQuietPeriodForDiagnostics
    h.clock.advance(quiet - 0.01)
    drainQueue()
    expectEqual(h.stub.count, 0, "1: just under the quiet period sends no preview request")
    h.clock.advance(0.02)
    drainQueue()
    expectEqual(h.stub.count, 1, "1: the quiet period sends one preview request")
    h.arrive("Hello")
    expect(h.previews.last?.source == "你好" && h.previews.last?.translation == "Hello", "1: the preview result goes only to the overlay")
    expectEqual(h.committed, "", "1: a pause never commits English")
    expectEqual(h.surface.markedText, "你好", "1: a pause leaves the marked Chinese unchanged")
}

/// 行为 1：再打字取消预览；拼音中不预览；超长文字不预览。
func checkPreviewCancelledByTyping() {
    section("1 preview cancelled by typing")
    let h = Harness()
    h.confirm("你")
    h.pause()
    expectEqual(h.stub.count, 1, "1: preview of the first character is requested")
    h.confirm("好")
    expect(h.stub.wasCancelled(0), "1: more typing cancels the in-flight preview")
    h.stub.deliverLate(.success("Hi"), request: 0)
    drainQueue()
    expect(h.previews.last?.translation != "Hi", "1: a cancelled preview result is not shown")
    let quiet = h.controller.currentQuietPeriodForDiagnostics
    h.clock.advance(quiet * 0.7)
    h.confirm("吗")
    h.clock.advance(quiet * 0.7)
    drainQueue()
    expectEqual(h.stub.count, 1, "1: typing restarts the quiet timer")
    h.typePinyin("ni")
    h.pause()
    expectEqual(h.stub.count, 1, "1: no preview request while pinyin is being typed")
}

/// 行为 1b（2026-11-05）：本机风格确认候选即发预览、不等停手；打拼音不打断在途的预览，
/// 整段变了才取消旧的；回车时在途的同段预览直接拿来上屏；大模型风格仍等停手；节奏存在本机。
func checkLocalStylePreviewsImmediately() {
    section("1b local styles preview at once")
    let h = Harness(waitsForPause: false)
    h.confirm("你")
    h.settle()
    expectEqual(h.stub.texts, ["你"], "1b: confirming sends the preview at once, no pause needed")
    h.typePinyin("h")
    h.typePinyin("hao")
    expect(!h.stub.wasCancelled(0), "1b: typing pinyin does not cancel the in-flight preview")
    h.arrive("You", request: 0)
    expect(h.previews.last?.source == "你" && h.previews.last?.translation == "You", "1b: the preview shows while pinyin is being typed")
    expectEqual(h.stub.count, 1, "1b: pinyin letters send no request")
    h.confirm("好")
    h.settle()
    expectEqual(h.stub.texts, ["你", "你好"], "1b: the next confirmation previews the whole sentence at once")
    h.confirm("吗")
    expect(h.stub.wasCancelled(1), "1b: a changed sentence cancels the older in-flight preview")
    h.settle()
    expectEqual(h.stub.texts.last, "你好吗", "1b: the changed sentence is previewed at once")
    h.press(.enter)
    expect(!h.stub.wasCancelled(2), "1b: Enter keeps the in-flight preview of the same sentence")
    h.arrive("How are you?", request: 2)
    expectEqual(h.committed, "How are you?", "1b: Enter commits the preview's result as soon as it arrives")
    expect(h.stub.count == 4 && h.stub.wasCancelled(3), "1b: the Enter request for the same text is cancelled")
    expect(!h.controller.isHolding, "1b: nothing is left held")

    let b = Harness(waitsForPause: false)
    b.confirm("你好")
    b.settle()
    b.arrive("Hello")
    b.confirm("吗")
    b.settle()
    b.arrive("How are you?")
    b.press(.backspace)
    b.settle()
    expectEqual(b.stub.count, 2, "1b: backspacing back to a cached sentence sends no request")
    expectEqual(b.previews.last?.translation, "Hello", "1b: the cached preview shows at once")

    let api = Harness(waitsForPause: true)
    api.confirm("你好")
    api.settle()
    expectEqual(api.stub.count, 0, "1b: API styles still wait for a pause")
    api.pause()
    expectEqual(api.stub.count, 1, "1b: API styles preview after the pause")

    expectEqual(KeyiTypingRhythm().quietPeriod, 0.8, "1b: the wait before any rhythm is learned is 0.8 s")
    let suite = "com.keyi.checks.rhythm.\(UUID().uuidString)"
    if let defaults = UserDefaults(suiteName: suite) {
        let first = KeyiTypingRhythm(storage: defaults)
        for gap in [0.2, 0.25, 0.2, 0.3] { first.record(idleGap: gap) }
        let second = KeyiTypingRhythm(storage: defaults)
        expectEqual(second.sampleCount, 4, "1b: the learned rhythm survives a restart")
        expectEqual(second.quietPeriod, first.quietPeriod, "1b: the restarted rhythm keeps the learned wait")
        defaults.removePersistentDomain(forName: suite)
    } else {
        expect(false, "1b: could not open a scratch preferences suite")
    }
}

/// 行为 2：数字、空格、英文并入这一句；没有暂存时英文和数字直接上屏。（L2）
func checkDigitsAndEnglishJoin() {
    section("2 digits / spaces / English join the sentence (L2)")
    let h = Harness()
    h.confirm("我想买")
    h.confirm("3")
    h.confirm("个苹果")
    h.confirm(" ")
    h.typePinyin("ok")
    h.enterWithPinyin()
    h.confirm("。")
    expectEqual(h.stub.count, 0, "2/L2: 。 alone starts no request")
    h.press(.enter)
    expectEqual(h.stub.texts, ["我想买3个苹果 ok。"], "2/L2: Chinese, digits, spaces and English are translated as one paragraph")
    h.arrive("I want to buy 3 apples ok.")
    expectEqual(h.committed, "I want to buy 3 apples ok.", "2/L2: nothing is dropped; the whole sentence becomes English")

    // 用户 2026-12-02：英文开头的段落，开头的英文也要进翻译内容，不能直接上屏、回车就发出去。
    let plain = Harness()
    plain.confirm("3")
    expectEqual(plain.committed, "3", "2: with nothing held, a digit or symbol goes straight to the app")
    plain.confirm("@")
    expectEqual(plain.committed, "3@", "2: a lone @ goes straight in, so the app's mention menu still opens")
    plain.confirm("abc")
    expectEqual(plain.committed, "3@", "2: English that opens a paragraph is held, not sent to the app")
    expectEqual(plain.controller.heldText, "abc", "2: the opening English starts the held paragraph")
    expectEqual(plain.stub.count, 0, "2: text without Han is not translated while typing")
    plain.confirm("3你好")
    expectEqual(plain.controller.heldText, "abc3你好", "2: Chinese after the opening English joins the same paragraph")
    plain.press(.enter)
    expectEqual(plain.stub.texts, ["abc3你好"], "2: Enter translates the opening English together with the Chinese")
    plain.arrive("abc3 hello")
    expectEqual(plain.committed, "3@abc3 hello", "2: the whole paragraph becomes one translation")
}

/// 行为 2b（英文开头）：段落还只有英文时，空格是词间空格；回车、Esc、方向键原样上屏英文后交给应用。
func checkEnglishOpening() {
    section("2b English opening")
    let h = Harness()
    h.confirm("Hello")
    expectEqual(h.press(.space), .consumed, "2b: Space between opening English words stays with the paragraph")
    h.confirm("world")
    expectEqual(h.controller.heldText, "Hello world", "2b: the space joins the held English")
    expectEqual(h.committed, "", "2b: nothing reaches the app yet")
    h.confirm("，我们明天见")
    h.press(.enter)
    expectEqual(h.stub.texts, ["Hello world，我们明天见"], "2b: Enter sends the English opening and the Chinese as one paragraph")
    h.arrive("Hello world, see you tomorrow")
    expectEqual(h.committed, "Hello world, see you tomorrow", "2b: the translation replaces the whole paragraph")

    // 用户 2026-12-02：回车是把英文放进框里，不是发出去；下一下回车才交给应用。
    let n = Harness()
    n.confirm("auto")
    expectEqual(n.press(.enter), .consumed, "2b: Enter with only English held is not sent to the app")
    expectEqual(n.committed, "auto", "2b: Enter puts the English into the field unchanged")
    expect(!n.controller.isHolding, "2b: nothing is held after Enter")
    expectEqual(n.stub.count, 0, "2b: Enter sends no request for English")
    expectEqual(n.press(.enter), .passOn, "2b: the next Enter goes to the app")

    for key in [KeyiAutomaticTranslationKey.escape, .navigation] {
        let e = Harness()
        e.confirm("Hello")
        e.press(.space)
        e.confirm("world")
        expectEqual(e.press(key), .passOn, "2b: \(key) with only English held goes on to the app")
        expectEqual(e.committed, "Hello world", "2b: \(key) commits the English unchanged first")
        expect(!e.controller.isHolding, "2b: nothing is held after \(key)")
        expectEqual(e.stub.count, 0, "2b: \(key) sends no request for English")
    }

    let b = Harness()
    b.confirm("Hi")
    expectEqual(b.press(.backspace), .consumed, "2b: Backspace deletes inside the held English")
    expectEqual(b.controller.heldText, "H", "2b: one letter is gone")
    b.press(.backspace)
    expect(!b.controller.isHolding, "2b: deleting the last letter ends holding")
    expectEqual(b.press(.backspace), .passOn, "2b: Backspace then goes to the app")

    let c = Harness()
    c.confirm("Hello")
    expectEqual(c.press(.chord), .passOn, "2b: a chord commits the English and passes on")
    expectEqual(c.committed, "Hello", "2b: the chord left the English unchanged")

    let s = Harness()
    s.confirm("Hello")
    s.confirm("你好")
    expectEqual(s.press(.space), .consumed, "2b: once Chinese is held, Space keeps the original as before")
    expectEqual(s.committed, "Hello你好", "2b: Space commits the paragraph unchanged")
}

/// 行为 3（段落暂存）：。？！?! 和 . ; … ， 一样只是普通文字，整段留在下划线里；只有回车开始转换。
func checkSentenceTerminators() {
    section("3 terminators are ordinary characters")
    for mark in ["。", "？", "！", "?", "!", ".", ";", "…", "，"] {
        let t = Harness()
        t.confirm("好")
        t.confirm(mark)
        expectEqual(t.stub.count, 0, "3: \(mark) starts no request")
        expectEqual(t.surface.markedText, "好" + mark, "3: \(mark) stays in the held paragraph")
        expectEqual(t.committed, "", "3: \(mark) commits nothing")
        t.confirm("再见")
        expectEqual(t.controller.heldText, "好" + mark + "再见", "3: text after \(mark) joins the same paragraph")
        t.press(.enter)
        expectEqual(t.stub.texts, ["好" + mark + "再见"], "3: Enter sends the whole paragraph including \(mark)")
    }
}
