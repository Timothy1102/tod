import Testing
@testable import NotebookCore

@Suite("Markdown blocks")
struct MarkdownBlockTests {
    @Test func parsesEveryBlockKind() {
        let md = """
        # Title

        Intro with **bold**.

        - one
        - two
            - nested
        1. first
        2. second
        - [ ] open task ^t-91b2
        - [x] done task

        > quoted
        > still quoted

        ```swift
        let x = 1

        print(x)
        ```

        ---
        ### Small

        """
        let doc = BlockDocument(markdown: md)
        #expect(doc.blocks == [
            Block(.heading(1), text: "Title"),
            Block(.paragraph, InlineText([InlineRun("Intro with "), InlineRun("bold", .bold), InlineRun(".")])),
            Block(.bullet, text: "one"),
            Block(.bullet, text: "two"),
            Block(.bullet, text: "nested", indent: 1),
            Block(.numbered, text: "first"),
            Block(.numbered, text: "second"),
            Block(.checklist(checked: false), text: "open task", id: "t-91b2"),
            Block(.checklist(checked: true), text: "done task"),
            Block(.quote, text: "quoted\nstill quoted"),
            Block(.code(language: "swift"), text: "let x = 1\n\nprint(x)"),
            Block(.divider),
            Block(.heading(3), text: "Small"),
        ])
    }

    @Test func canonicalMarkdownRoundTripsExactly() {
        let samples = [
            "",
            "Hello\n",
            "# Title\n\nBody text.\n",
            "Line one\nline two\n\nNext paragraph\n",
            "- a\n- b\n    - c\n        - d\n    - e\n- f\n",
            "1. a\n2. b\n    1. x\n    2. y\n3. c\n",
            "- [ ] todo ^t-1\n- [x] done\n    - [ ] nested\n",
            "Para\n\n\n\nThree gaps above\n",
            "\n\nLeading gaps\n",
            "- a\n\n- b after a gap\n",
            "> quote line\n> second line\n\n> another quote\n",
            "```\ncode\n```\n",
            "````md\n```\nnested fence\n```\n````\n",
            "---\n",
            "Text **bold** *italic* ~~strike~~ ==mark== <u>under</u> `code` [link](https://example.com).\n",
            "***both*** and **bold *nested* bold**\n",
            "![image](../attachments/a.png) and [[Wiki Link]] and <br> stay\n",
            "Escaped \\*not italic\\* and snake_case and 5 * 3\n",
            "#\n\n-\n\n- [ ]\n",
            "1. one\n\n- bullet\n\n1. restarts\n",
            "Anchored paragraph ^p-1\n",
            "^only-anchor\n",
        ]
        for md in samples {
            let doc = BlockDocument(markdown: md)
            #expect(doc.markdown == md, "round trip of \(md.debugDescription) gave \(doc.markdown.debugDescription)")
        }
    }

    @Test func tolerantInput() {
        // Alternative syntax opens cleanly and is normalized on save.
        let md = "Title\r\n=====\r\n\r\n* star\r\n+ plus\r\n3) paren\r\n## Closed ##\r\n___\r\n\tindented\r\n"
        let doc = BlockDocument(markdown: md)
        #expect(doc.blocks.map(\.kind) == [.paragraph, .bullet, .bullet, .numbered, .heading(2), .divider, .paragraph])
        #expect(doc.blocks[4].content.plainText == "Closed")
        #expect(doc.blocks[6].content.plainText == "indented")
        #expect(doc.markdown == "Title\n\\=\\=\\=\\=\\=\n\n- star\n- plus\n1. paren\n\n## Closed\n\n---\n\nindented\n")
        // Saving the normalized form again changes nothing.
        #expect(BlockDocument(markdown: doc.markdown).markdown == doc.markdown)
    }

    @Test func listContinuationLines() {
        let doc = BlockDocument(markdown: "- first line\n  second line\nlazy line\n")
        #expect(doc.blocks == [Block(.bullet, text: "first line\nsecond line\nlazy line")])
        #expect(doc.markdown == "- first line\n  second line\n  lazy line\n")
    }

    @Test func numberingSkipsNestedItemsAndRestartsAfterOtherBlocks() {
        let doc = BlockDocument([
            Block(.numbered, text: "a"),
            Block(.bullet, text: "sub", indent: 1),
            Block(.numbered, text: "b"),
            Block(),
            Block(.numbered, text: "c"),
            Block(.paragraph, text: "break"),
            Block(.numbered, text: "d"),
        ])
        #expect(doc.markdown == "1. a\n    - sub\n2. b\n\n3. c\n\nbreak\n\n1. d\n")
    }

    @Test func plainText() {
        let doc = BlockDocument(markdown: "# T\n\nSome **bold** [link](x)\n\n---\n\n- [ ] item\n")
        #expect(doc.plainText == "T\nSome bold link\nitem")
    }
}

@Suite("Markdown inline")
struct MarkdownInlineTests {
    @Test func emphasisRules() {
        #expect(MarkdownParser.parseInline("**a** *b* _c_ __d__").runs == [
            InlineRun("a", .bold), InlineRun(" "), InlineRun("b", .italic), InlineRun(" "),
            InlineRun("c", .italic), InlineRun(" "), InlineRun("d", .bold),
        ])
        #expect(MarkdownParser.parseInline("***x***").runs == [InlineRun("x", [.bold, .italic])])
        #expect(MarkdownParser.parseInline("snake_case_name").runs == [InlineRun("snake_case_name")])
        #expect(MarkdownParser.parseInline("5 * 3 * 2").runs == [InlineRun("5 * 3 * 2")])
        #expect(MarkdownParser.parseInline("** not bold **").runs == [InlineRun("** not bold **")])
        #expect(MarkdownParser.parseInline("~~gone~~ ~single~ ==hi== =x=").runs == [
            InlineRun("gone", .strikethrough), InlineRun(" ~single~ "), InlineRun("hi", .highlight), InlineRun(" =x="),
        ])
    }

    @Test func codeSpansAndEscapes() {
        #expect(MarkdownParser.parseInline("a `b **c**` d").runs == [InlineRun("a "), InlineRun("b **c**", .code), InlineRun(" d")])
        #expect(MarkdownParser.parseInline("`` a ` b ``").runs == [InlineRun("a ` b", .code)])
        #expect(MarkdownParser.parseInline("\\*x\\* \\a").runs == [InlineRun("*x* \\a")])
        #expect(MarkdownParser.parseInline("unclosed `tick").runs == [InlineRun("unclosed `tick")])
    }

    @Test func links() {
        #expect(MarkdownParser.parseInline("see [the **docs**](https://x.y/a_(b)) now").runs == [
            InlineRun("see "), InlineRun("the ", link: "https://x.y/a_(b)"), InlineRun("docs", .bold, link: "https://x.y/a_(b)"), InlineRun(" now"),
        ])
        #expect(MarkdownParser.parseInline("[a](<with space> \"title\")").runs == [InlineRun("a", link: "with space")])
        #expect(MarkdownParser.parseInline("[not a link] (x)").runs == [InlineRun("[not a link] (x)")])
    }

    @Test func underlineAndRaw() {
        #expect(MarkdownParser.parseInline("<u>under **both**</u>").runs == [InlineRun("under ", .underline), InlineRun("both", [.underline, .bold])])
        #expect(MarkdownParser.parseInline("x <u>open").runs == [InlineRun("x "), InlineRun("<u>", .raw), InlineRun("open")])
        #expect(MarkdownParser.parseInline("a ![i](p.png) [[Note]] <https://a.b>").runs == [
            InlineRun("a "), InlineRun("![i](p.png)", .raw), InlineRun(" "), InlineRun("[[Note]]", .raw), InlineRun(" "), InlineRun("<https://a.b>", .raw),
        ])
    }

    @Test func writerEscapesOnlyWhereNeeded() {
        func md(_ text: String, _ kind: Block.Kind = .paragraph) -> String {
            BlockDocument([Block(kind, text: text)]).markdown
        }
        #expect(md("snake_case and 5 * 3 and a = b") == "snake_case and 5 * 3 and a = b\n")
        #expect(md("*stars* `tick` ~~x~~ ==y==") == "\\*stars\\* \\`tick\\` \\~\\~x\\~\\~ \\=\\=y\\=\\=\n")
        #expect(md("# not heading\n- not list\n1. not numbered\n> not quote") == "\\# not heading\n\\- not list\n1\\. not numbered\n\\> not quote\n")
        #expect(md("[not](link) and <tag>") == "\\[not](link) and \\<tag>\n")
        #expect(md("ends with ^anchor") == "ends with \\^anchor\n")
        #expect(md("[ ] not a task", .bullet) == "- \\[ ] not a task\n")
        #expect(md("Hello! C:\\path\\") == "Hello! C:\\path\\\\\n")
    }

    @Test func writerMovesWhitespaceOutOfMarks() {
        let doc = BlockDocument([Block(.paragraph, InlineText([InlineRun("a"), InlineRun(" bold ", .bold), InlineRun("b")]))])
        #expect(doc.markdown == "a **bold** b\n")
    }

    @Test func linkBeforeBangIsNotAnImage() {
        let doc = BlockDocument([Block(.paragraph, InlineText([InlineRun("Wow!"), InlineRun("site", link: "https://a.b")]))])
        #expect(doc.markdown == "Wow\\![site](https://a.b)\n")
        #expect(BlockDocument(markdown: doc.markdown) == doc)
    }
}

@Suite("Markdown round-trip property")
struct MarkdownPropertyTests {
    /// Random documents with every run randomly formatted: writing then reading back never
    /// changes the text or the block structure, and the written form is stable (saving twice
    /// gives the same file). Marks can be lost only where Markdown has no way to write them
    /// (dense combinations of marks right next to punctuation); without punctuation that is rare.
    @Test(arguments: [false, true])
    func randomDocuments(punctuation: Bool) {
        var rng = SplitMix(seed: punctuation ? 7 : 42)
        var markMismatches = 0
        let iterations = 2000
        for _ in 0..<iterations {
            let doc = Self.randomDocument(&rng, punctuation: punctuation)
            let md = doc.markdown
            let back = BlockDocument(markdown: md)
            #expect(back.plainText == doc.plainText, "text changed for \(md.debugDescription)")
            #expect(back.blocks.map(\.kind) == doc.blocks.map(\.kind), "kinds changed for \(md.debugDescription)")
            #expect(back.markdown == md, "not stable: \(md.debugDescription) → \(back.markdown.debugDescription)")
            if back != doc { markMismatches += 1 }
        }
        if !punctuation {
            #expect(markMismatches < iterations / 100)
        }
    }

    static func randomDocument(_ rng: inout SplitMix, punctuation: Bool) -> BlockDocument {
        var blocks: [Block] = []
        for _ in 0..<rng.int(1...6) {
            switch rng.int(0...9) {
            case 0: blocks.append(Block(.heading(rng.int(1...3)), randomInline(&rng, punctuation: punctuation, lines: false)))
            case 1: blocks.append(Block(.bullet, randomInline(&rng, punctuation: punctuation), indent: rng.int(0...1)))
            case 2: blocks.append(Block(.numbered, randomInline(&rng, punctuation: punctuation)))
            case 3: blocks.append(Block(.checklist(checked: rng.int(0...1) == 1), randomInline(&rng, punctuation: punctuation)))
            case 4: blocks.append(Block(.quote, randomInline(&rng, punctuation: punctuation)))
            case 5: blocks.append(Block(.code(language: rng.int(0...1) == 0 ? "" : "js"), text: randomWord(&rng, alphabet: "ab `*\n#-", length: 0...12)
                .split(separator: "\n", omittingEmptySubsequences: false).joined(separator: "\n")))
            case 6: blocks.append(Block(.divider))
            case 7 where !blocks.isEmpty: blocks.append(Block())
            default: blocks.append(Block(.paragraph, randomInline(&rng, punctuation: punctuation), id: rng.int(0...5) == 0 ? "id-\(rng.int(1...9))" : nil))
            }
        }
        // Nested items need a parent; trailing empty paragraphs are not written.
        for k in blocks.indices where blocks[k].indent > 0 {
            if k == 0 || !blocks[k - 1].kind.isList { blocks[k].indent = 0 }
        }
        while blocks.last?.isEmptyParagraph == true { blocks.removeLast() }
        return BlockDocument(blocks)
    }

    static func randomInline(_ rng: inout SplitMix, punctuation: Bool, lines: Bool = true) -> InlineText {
        let alphabet = punctuation ? "ab ab*_`~=<>[]()!#-+.1\\^" : "abc de"
        var text = InlineText()
        for _ in 0..<rng.int(1...4) {
            var marks: InlineMarks = []
            for m in [InlineMarks.bold, .italic, .strikethrough, .highlight, .underline, .code] where rng.int(0...4) == 0 {
                marks.insert(m)
            }
            let link: String? = rng.int(0...6) == 0 ? ["https://a.b/c", "x y", "p(q)"][rng.int(0...2)] : nil
            var word = randomWord(&rng, alphabet: alphabet, length: 1...6).trimmingCharacters(in: .whitespaces)
            if word.isEmpty { word = "w" }
            if lines && !marks.contains(.code) && rng.int(0...8) == 0 { word += "\nline" }
            text.append(InlineRun(word, marks, link: link))
        }
        // Normalize what Markdown cannot express, so the test checks the rest:
        // no blank or space-edged lines, and the block is not empty.
        var plain = text.plainText
        let fixedLines = plain.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if fixedLines.contains(where: \.isEmpty) || fixedLines.joined(separator: "\n") != plain {
            plain = fixedLines.filter { !$0.isEmpty }.joined(separator: " ")
            return InlineText(plain.isEmpty ? "x" : plain)
        }
        return text
    }

    static func randomWord(_ rng: inout SplitMix, alphabet: String, length: ClosedRange<Int>) -> String {
        let chars = Array(alphabet)
        return String((0..<rng.int(length)).map { _ in chars[rng.int(0...(chars.count - 1))] })
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
}
