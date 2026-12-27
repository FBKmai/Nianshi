import Foundation

/// 仅供未配置 AI 的桌面录音入口调用。原始转写由调用方另存。
enum LocalVoiceClassifier {
    private static let titleLimit = 40
    private static let filler = #"^(?:(?:嗯|呃|(?:那个|就是)(?=[，,\s])|(?:帮我)?记(?:录一下|一下|下|一个|个)|帮我记录)[\s，,。:：]*)+"#
    private static let ideaCue = #"^(?:(?:我?(?:有|(?:突然)?想到)了?)?(?:一?个)?(?:想法|灵感|点子)是?|我想到可以|可以考虑)[\s，,：:]*"#
    private static let taskCue = #"^(?:待办(?:事项)?|记得|别忘了?|我?需要|我要(?!不|是))[\s，,：:]*"#
    private static let action = #"^(?:(?:买|预约|提交|回复|联系|整理|把.+发给).+|取快递|给.+(?:打电话|发邮件))$"#

    // 只识别核对信号，不拆条、不解释口误，也不推算日期或提醒。
    private static let reviewSignals = [
        #"[，,。.!！?？；;、]|然后|还[有要]|另外|顺便|再|同时|以及|和|并且|或者"#,
        #"不|没|别|取消|算了|改[成为]|还是|可能|也许|已经|了|[吗呢吧]$|^[这那]个(事情?)?$|待办|灵感|想法|记得|我要|我想到"#,
        #"提醒|闹钟|日历|日程|截止|提前|稍后|待会|等会|下班|[今明昨后前][天早晚年]|早上|[上中下]午|晚上|凌晨"#,
        #"星期|礼拜|[本这上下每]个?[周月]|周[一二三四五六日天末]|月底|每天|每年"#,
        #"[\d零〇一二两三四五六七八九十半]\s*(?:[年日号点时分秒天周]|个?(?:小时|月)|[:：/.-]\s*\d)"#
    ]

    static func classify(_ text: String) -> Proposal? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        // 只去掉开头的口头词和一个意图，保留正文中的同名词和纠正语。
        let spoken = raw.replacingOccurrences(of: filler, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。.!！ "))
        let idea = spoken.range(of: ideaCue, options: .regularExpression)
        let cue = idea ?? spoken.range(of: taskCue, options: .regularExpression)
        let body = cue.map { String(spoken[$0.upperBound...]) } ?? spoken
        let confident = (2...titleLimit).contains(body.count) &&
            (cue != nil || body.range(of: action, options: .regularExpression) != nil)
        // Check boundaries in the original take before any cue can consume whitespace.
        let needsReview = raw.contains(where: \.isNewline) || !confident || reviewSignals.contains {
            body.range(of: $0, options: .regularExpression) != nil
        }
        let title = String((body.isEmpty ? raw : body).prefix(titleLimit))
        return Proposal(kind: idea == nil ? .task : .idea, title: title, needsReview: needsReview)
    }
}
