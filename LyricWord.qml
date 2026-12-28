import QtQuick
import QtQuick.Effects

// One word. Ultra-lightweight when idle (single Text node, zero Repeaters/MultiEffects);
// mounts per-letter animated slices lazily ONLY while actively sung / settling.
Item {
    id: word

    property var data_: null
    property real time: 0
    property bool live: false
    property bool past: false
    property real size: 24
    property string family: ""
    property color bright: "white"
    property color dim: "gray"
    property color accent: "violet"
    property bool glow: true
    property bool bounce: true
    property var metrics: null

    readonly property real span: Math.max(0.05, data_.e - data_.b)
    readonly property bool joined: /[\u0590-\u08ff\u0900-\u0dff]/.test(data_.t)
    // Pre-mount per-letter layer slightly before word starts and keep until slow settle finishes
    readonly property bool active: live && time >= data_.b - 0.25 && time < data_.e + 1.45

    // Per-letter geometry and timing (computed ONLY while this word is active)
    readonly property var letters: {
        if (!active || !metrics) return [];
        const parts = (data_ && data_.parts) ? data_.parts : [];
        const out = [];
        let before = "";
        for (let pi = 0; pi < parts.length; pi++) {
            const part = parts[pi];
            const chars = joined
                ? [part.t]
                : (part.t.match(/(?:[\ud800-\udbff][\udc00-\udfff]|[^\u0300-\u036f])[\u0300-\u036f]*/g) || [part.t]);
            const pDur = Math.max(0.02, part.e - part.b);
            const step = pDur / chars.length;
            for (let ci = 0; ci < chars.length; ci++) {
                const c = chars[ci];
                const x = metrics.advanceWidth(before);
                before += c;
                const w = Math.max(0.5, metrics.advanceWidth(before) - x);
                const start = part.b + ci * step;
                out.push({ c: c, x: x, w: w, cx: x + w * 0.5, start: start, end: start + step, step: step });
            }
        }
        return out;
    }

    readonly property real wordWidth: Math.max(1, plain.implicitWidth)
    readonly property real softEdge: Math.min(word.size * 0.42, Math.max(4, wordWidth * 0.24))

    // Exact 0..1 fill progress across the word's letters (0 at data_.b, 1 strictly at data_.e)
    readonly property real fillRatio: {
        if (!live) return past ? 1 : 0;
        if (time <= data_.b) return 0;
        if (time >= data_.e) return 1;
        const ls = letters;
        if (!ls.length) {
            return Math.max(0, Math.min(1, (time - data_.b) / span));
        }
        let px = 0;
        for (let i = 0; i < ls.length; i++) {
            const l = ls[i];
            if (time <= l.start) break;
            if (time >= l.end) {
                px = l.x + l.w;
            } else {
                const frac = (time - l.start) / Math.max(0.015, l.step);
                px = l.x + l.w * Math.max(0, Math.min(1, frac));
                break;
            }
        }
        return Math.max(0, Math.min(1, px / wordWidth));
    }

    // Leading front of the soft sweep: 0 at start, wordWidth + softEdge strictly at end
    readonly property real frontX: fillRatio * (wordWidth + softEdge)
    // Peak center of the letter-by-letter ripple wave
    readonly property real waveCenterX: frontX - softEdge * 0.45

    // Overall wave fade-in/out envelope with velvety cosine attack & release
    readonly property real waveEnvelope: {
        if (!word.bounce || !word.live) return 0;
        const t = word.time - word.data_.b;
        if (t <= 0) return 0;
        const after = word.time - word.data_.e;
        if (after <= 0) {
            const a = Math.min(1.0, t / Math.min(0.22, Math.max(0.10, word.span * 0.35)));
            return 0.5 - 0.5 * Math.cos(a * Math.PI);
        }
        const release = 0.45;
        if (after >= release) return 0;
        const r = 1 - (after / release);
        return 0.5 - 0.5 * Math.cos(r * Math.PI);
    }

    // Very slow, smooth harmonic pulse synchronizing word hop & horizontal stretch:
    // rises gently to the midpoint (50%) of the word, then slowly drifts back down
    readonly property real wordPulse: {
        if (!word.bounce || !word.live) return 0;
        const t = word.time - word.data_.b;
        if (t <= 0) return 0;
        const half = Math.max(0.38, word.span * 0.5);
        const decayDur = Math.max(0.95, half + 0.72);
        if (t >= half + decayDur) return 0;

        // Smooth duration scaling so even medium words float noticeably while staying gentle
        const durFactor = Math.min(1.0, word.span / 1.0);
        const amp = 0.22 + 0.78 * Math.sin(durFactor * Math.PI * 0.5);

        let u;
        if (t <= half) {
            u = t / half;
        } else {
            u = 1.0 - (t - half) / decayDur;
        }
        u = Math.max(0, Math.min(1, u));
        // Soft raised-cosine bell (slow, buoyant float without abrupt acceleration)
        return amp * (0.5 - 0.5 * Math.cos(u * Math.PI));
    }

    // Soft, restrained Gaussian ripple locked to the moving fill edge
    function letterSwell(l) {
        if (!word.bounce || !word.live || !l || word.waveEnvelope <= 0.001) return 0;
        const sigma = Math.max(10, word.size * 0.95);
        const d = word.waveCenterX - l.cx;
        return Math.exp(-(d * d) / (2 * sigma * sigma)) * word.waveEnvelope;
    }

    readonly property real letterScaleAmp: 0.055

    // Minimal letter spread so scaled letters never clip each other without expanding word width
    readonly property var letterSpread: {
        const ls = letters;
        if (!active || !word.bounce || ls.length <= 1) return [];
        const grows = [];
        let total = 0;
        for (let i = 0; i < ls.length; i++) {
            const g = ls[i].w * word.letterScaleAmp * 0.30 * word.letterSwell(ls[i]);
            grows.push(g);
            total += g;
        }
        const offsets = [];
        let acc = 0;
        for (let i = 0; i < grows.length; i++) {
            offsets.push(acc + grows[i] * 0.5 - total * 0.5);
            acc += grows[i];
        }
        return offsets;
    }

    readonly property bool heldGlow: word.glow && !data_.est && word.span >= 0.85 && word.wordPulse > 0.15
    readonly property bool useLetters: word.active && word.letters.length > 0

    implicitWidth: plain.implicitWidth + (data_.space ? (metrics ? metrics.advanceWidth(" ") : word.size * 0.32) : 0)
    implicitHeight: plain.implicitHeight * 1.22

    Item {
        id: wordBody
        width: plain.implicitWidth
        height: plain.implicitHeight
        y: word.size * 0.11

        // Synchronized word hop + subtle horizontal stretch (max +4%) driven by the same pulse
        transform: [
            Translate {
                y: -word.size * 0.095 * word.wordPulse
            },
            Scale {
                origin.x: wordBody.width / 2
                origin.y: wordBody.height / 2
                xScale: 1 + 0.04 * word.wordPulse
                yScale: 1.0
            }
        ]

        // Static text when word is not actively animating (past words stay in fill accent color)
        Text {
            id: plain
            visible: !word.useLetters || !lettersLoader.item
            text: word.data_.t
            textFormat: Text.PlainText
            color: word.past ? word.accent : word.dim
            font.family: word.family
            font.pixelSize: word.size
            font.bold: true
            font.kerning: false
        }

        // Lazy per-letter layer: ONLY instantiated for the 1-2 actively sung words at a time
        Loader {
            id: lettersLoader
            anchors.fill: parent
            active: word.useLetters
            sourceComponent: Item {
                id: lettersLayer
                layer.enabled: word.heldGlow
                layer.effect: word.heldGlow ? heldGlowComp : null

                Component {
                    id: heldGlowComp
                    MultiEffect {
                        shadowEnabled: true
                        shadowColor: word.accent
                        shadowBlur: 0.75
                        shadowOpacity: Math.min(0.85, word.wordPulse * 0.9)
                        shadowVerticalOffset: 0
                        autoPaddingEnabled: true
                    }
                }

                Repeater {
                    model: word.letters

                    Item {
                        id: letterItem
                        required property var modelData
                        required property int index

                        readonly property real swell: word.letterSwell(modelData)

                        x: modelData.x + (word.letterSpread[index] || 0)
                        y: -word.size * 0.025 * swell
                        width: modelData.w
                        height: plain.implicitHeight
                        scale: 1 + word.letterScaleAmp * swell
                        transformOrigin: Item.Bottom

                        // Un-sung dim glyph
                        Text {
                            text: letterItem.modelData.c
                            textFormat: Text.PlainText
                            color: word.dim
                            font: plain.font
                        }

                        // Smooth 2-slice progressive fill per letter synced strictly to word.frontX (half the QML items of 4-slice)
                        Repeater {
                            model: 2
                            Item {
                                required property int index
                                readonly property real sliceW: letterItem.width / 2
                                readonly property real sliceCenter: letterItem.modelData.x + (index + 0.5) * sliceW

                                x: index * sliceW
                                y: 0
                                width: sliceW + 0.4
                                height: letterItem.height
                                clip: true
                                opacity: Math.max(0, Math.min(1, (word.frontX - sliceCenter) / word.softEdge))
                                visible: opacity > 0.01

                                Text {
                                    x: -parent.x
                                    text: letterItem.modelData.c
                                    textFormat: Text.PlainText
                                    color: word.accent
                                    font: plain.font
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
