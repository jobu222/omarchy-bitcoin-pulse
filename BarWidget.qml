import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "e.bitcoin"

  property bool panelOpen: false
  property real price: 0
  property real openPrice: 0
  property real highPrice: 0
  property real lowPrice: 0
  property int fearGreed: -1
  property int previousFearGreed: -1
  property string fearGreedLabel: "Loading"
  property var candles: []
  property string errorText: ""
  property date updatedAt: new Date(0)

  readonly property real changePercent: openPrice > 0 ? ((price - openPrice) / openPrice) * 100 : 0
  readonly property bool rising: changePercent >= 0
  readonly property string directionGlyph: rising ? "▲" : "▼"
  readonly property color directionColor: rising ? "#73daca" : "#f7768e"
  readonly property bool opened: panelOpen
  readonly property bool popoutSwitchClosing: panel.popoutSwitchClosing

  readonly property int maxResponseBytes: 16384
  readonly property int maxCandles: 25
  readonly property int maxExternalStringLength: 32

  function isObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value)
  }

  function boundedNumber(value, minimum, maximum) {
    if ((typeof value !== "number" && typeof value !== "string")
        || (typeof value === "string" && (value.length === 0
            || value.length > maxExternalStringLength
            || !/^-?[0-9]+(?:\.[0-9]+)?$/.test(value))))
      throw new Error("Invalid numeric value")

    var number = Number(value)
    if (!isFinite(number) || number < minimum || number > maximum)
      throw new Error("Numeric value out of range")
    return number
  }

  function boundedInteger(value, minimum, maximum) {
    var number = boundedNumber(value, minimum, maximum)
    if (Math.floor(number) !== number) throw new Error("Expected integer")
    return number
  }

  function boundedString(value) {
    if (typeof value !== "string") throw new Error("Expected string")
    return value.slice(0, maxExternalStringLength)
  }

  function compactPrice(value) {
    if (!isFinite(value) || value <= 0) return "—"
    if (value >= 1000) return "$" + (value / 1000).toFixed(1) + "K"
    return "$" + value.toFixed(0)
  }

  function fullPrice(value) {
    if (!isFinite(value) || value <= 0) return "—"
    return "$" + Math.round(value).toLocaleString(Qt.locale("en_US"), "f", 0)
  }

  function signedPercent(value) {
    if (!isFinite(value)) return "—"
    return (value >= 0 ? "+" : "") + value.toFixed(2) + "%"
  }

  function sentimentColor(value) {
    if (value < 0) return root.bar ? root.bar.foreground : Color.foreground
    if (value < 25) return "#f7768e"
    if (value < 45) return "#ff9e64"
    if (value < 56) return "#e0af68"
    if (value < 75) return "#9ece6a"
    return "#73daca"
  }

  function refresh() {
    if (!priceProc.running) priceProc.running = true
    if (!sentimentProc.running) sentimentProc.running = true
    if (!chartProc.running) {
      var end = new Date()
      var start = new Date(end.getTime() - 24 * 60 * 60 * 1000)
      chartProc.command = ["curl", "-fsS", "--max-time", "6", "--max-filesize", String(maxResponseBytes),
        "https://api.exchange.coinbase.com/products/BTC-USD/candles?granularity=3600&start="
          + encodeURIComponent(start.toISOString()) + "&end=" + encodeURIComponent(end.toISOString())]
      chartProc.running = true
    }
  }

  function open() {
    panelOpen = true
    refresh()
  }

  function close() { panelOpen = false }
  function toggle() { panelOpen ? close() : open() }
  function closeForPopoutSwitch() { panelOpen = false }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: priceProc
    command: ["curl", "-fsS", "--max-time", "6", "--max-filesize", String(root.maxResponseBytes),
      "https://api.exchange.coinbase.com/products/BTC-USD/stats"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var report = JSON.parse(String(text || ""))
          if (!root.isObject(report)) throw new Error("Expected price object")
          var price = root.boundedNumber(report.last, 0.01, 1000000000)
          var openPrice = root.boundedNumber(report.open, 0.01, 1000000000)
          var highPrice = root.boundedNumber(report.high, 0.01, 1000000000)
          var lowPrice = root.boundedNumber(report.low, 0.01, 1000000000)
          if (lowPrice > highPrice) throw new Error("Invalid price range")
          root.price = price
          root.openPrice = openPrice
          root.highPrice = highPrice
          root.lowPrice = lowPrice
          root.updatedAt = new Date()
          root.errorText = ""
        } catch (e) {
          root.errorText = "Bitcoin price is temporarily unavailable"
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && root.price <= 0) root.errorText = "Bitcoin price is temporarily unavailable"
    }
  }

  Process {
    id: sentimentProc
    command: ["curl", "-fsS", "--max-time", "6", "--max-filesize", String(root.maxResponseBytes),
      "https://api.alternative.me/fng/?limit=2&format=json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var report = JSON.parse(String(text || ""))
          if (!root.isObject(report) || !Array.isArray(report.data)
              || report.data.length < 1 || report.data.length > 2
              || !root.isObject(report.data[0]))
            throw new Error("Expected sentiment data")
          var fearGreed = root.boundedInteger(report.data[0].value, 0, 100)
          var fearGreedLabel = root.boundedString(report.data[0].value_classification)
          var previousFearGreed = -1
          if (report.data.length === 2) {
            if (!root.isObject(report.data[1])) throw new Error("Expected previous sentiment data")
            previousFearGreed = root.boundedInteger(report.data[1].value, 0, 100)
          }
          root.fearGreed = fearGreed
          root.fearGreedLabel = fearGreedLabel
          root.previousFearGreed = previousFearGreed
          root.updatedAt = new Date()
        } catch (e) {
          if (!root.errorText) root.errorText = "Fear & Greed is temporarily unavailable"
        }
      }
    }
  }

  Process {
    id: chartProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var report = JSON.parse(String(text || ""))
          if (!Array.isArray(report) || report.length < 2 || report.length > root.maxCandles)
            throw new Error("Expected bounded candle array")
          var candles = report.map(function(candle) {
            if (!Array.isArray(candle) || candle.length !== 6)
              throw new Error("Invalid candle")
            var low = root.boundedNumber(candle[1], 0.01, 1000000000)
            var high = root.boundedNumber(candle[2], 0.01, 1000000000)
            var open = root.boundedNumber(candle[3], 0.01, 1000000000)
            var close = root.boundedNumber(candle[4], 0.01, 1000000000)
            root.boundedNumber(candle[5], 0, 1000000000)
            if (low > high || open < low || open > high || close < low || close > high)
              throw new Error("Invalid candle range")
            return {
              timestamp: root.boundedInteger(candle[0], 0, 4102444800),
              close: close
            }
          })
          candles.sort(function(a, b) { return a.timestamp - b.timestamp })
          root.candles = candles.map(function(candle) { return candle.close })
        } catch (e) {
          if (!root.errorText) root.errorText = "Price history is temporarily unavailable"
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && root.candles.length === 0 && !root.errorText)
        root.errorText = "Price history is temporarily unavailable"
    }
  }

  Timer {
    interval: 60000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    bar: root.bar
    text: root.vertical ? "₿" : "₿ " + root.compactPrice(root.price) + " " + root.directionGlyph
    foreground: root.price > 0 ? root.directionColor : (root.bar ? root.bar.foreground : Color.foreground)
    tooltipText: root.price > 0
      ? "Bitcoin " + root.fullPrice(root.price) + " · " + root.signedPercent(root.changePercent) + " today"
      : "Loading Bitcoin price…"
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton || mouseButton === Qt.RightButton) root.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.panelOpen
    focusTarget: keyCatcher
    contentWidth: fittedContentWidth(Style.space(360))
    contentHeight: fittedContentHeight(content.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()

      Column {
        id: content
        width: parent.width
        spacing: Style.space(18)

        Row {
          width: parent.width
          spacing: Style.space(14)

          Text {
            id: bitcoinMark
            text: "₿"
            color: "#f7931a"
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: 42
            font.bold: true
          }

          Column {
            id: priceInfo
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)
            Text {
              text: "BITCOIN · BTC/USD"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.35)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.letterSpacing: 1
            }
            Text {
              text: root.fullPrice(root.price)
              color: root.bar ? root.bar.foreground : Color.foreground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.display
              font.bold: true
            }
          }

          Item {
            width: Math.max(0, parent.width - bitcoinMark.implicitWidth
                            - priceInfo.implicitWidth - changeInfo.implicitWidth
                            - parent.spacing * 3)
            height: 1
          }

          Column {
            id: changeInfo
            width: Math.max(changeValue.implicitWidth, changeCaption.implicitWidth)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)
            Text {
              id: changeValue
              anchors.right: parent.right
              text: root.directionGlyph + " " + root.signedPercent(root.changePercent)
              color: root.directionColor
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              id: changeCaption
              anchors.right: parent.right
              text: "SINCE UTC OPEN"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.45)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
        }

        Column {
          width: parent.width
          spacing: Style.space(6)

          Row {
            width: parent.width
            Text {
              text: "24 HOUR MOVEMENT"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.4)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.letterSpacing: 1
            }
            Item { width: Math.max(0, parent.width - 205); height: 1 }
            Text {
              text: root.candles.length > 1 ? root.candles.length + " hourly closes" : "Loading…"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.45)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          Item {
            width: parent.width
            height: Style.space(94)

            Canvas {
              id: chart
              anchors.fill: parent

              Connections {
                target: root
                function onCandlesChanged() { chart.requestPaint() }
                function onDirectionColorChanged() { chart.requestPaint() }
              }

              onWidthChanged: requestPaint()
              onHeightChanged: requestPaint()
              onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)

                var values = root.candles
                if (!values || values.length < 2) return

                var minimum = Math.min.apply(Math, values)
                var maximum = Math.max.apply(Math, values)
                var span = Math.max(1, maximum - minimum)
                var inset = 4
                var plotHeight = height - inset * 2

                ctx.strokeStyle = Qt.rgba(1, 1, 1, 0.08)
                ctx.lineWidth = 1
                for (var grid = 1; grid < 4; grid++) {
                  var gridY = Math.round(height * grid / 4) + 0.5
                  ctx.beginPath()
                  ctx.moveTo(0, gridY)
                  ctx.lineTo(width, gridY)
                  ctx.stroke()
                }

                function pointX(index) { return index * width / (values.length - 1) }
                function pointY(value) { return inset + (maximum - value) * plotHeight / span }

                ctx.beginPath()
                ctx.moveTo(pointX(0), pointY(values[0]))
                for (var i = 1; i < values.length; i++) ctx.lineTo(pointX(i), pointY(values[i]))
                ctx.lineTo(width, height)
                ctx.lineTo(0, height)
                ctx.closePath()
                ctx.globalAlpha = 0.14
                ctx.fillStyle = root.directionColor
                ctx.fill()
                ctx.globalAlpha = 1

                ctx.beginPath()
                ctx.moveTo(pointX(0), pointY(values[0]))
                for (var j = 1; j < values.length; j++) ctx.lineTo(pointX(j), pointY(values[j]))
                ctx.strokeStyle = root.directionColor
                ctx.lineWidth = 2
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.stroke()
              }
            }
          }

          Row {
            width: parent.width
            Text {
              text: "24H AGO"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.5)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
            }
            Item { width: Math.max(0, parent.width - 105); height: 1 }
            Text {
              text: "NOW"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.5)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.caption
            }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: Qt.rgba(1, 1, 1, 0.1)
        }

        Row {
          width: parent.width
          spacing: Style.space(30)

          Column {
            width: (parent.width - parent.spacing) / 2
            spacing: Style.space(5)
            Text {
              text: "FEAR & GREED"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.4)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.letterSpacing: 1
            }
            Text {
              text: root.fearGreed >= 0 ? root.fearGreed + " · " + root.fearGreedLabel : "—"
              textFormat: Text.PlainText
              color: root.sentimentColor(root.fearGreed)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              text: root.previousFearGreed >= 0 ? "Yesterday: " + root.previousFearGreed : ""
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.35)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }

          Column {
            width: (parent.width - parent.spacing) / 2
            spacing: Style.space(5)
            Text {
              text: "24H RANGE"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.4)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.letterSpacing: 1
            }
            Text {
              text: root.fullPrice(root.lowPrice) + " — " + root.fullPrice(root.highPrice)
              color: root.bar ? root.bar.foreground : Color.foreground
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }
            Text {
              text: root.updatedAt.getTime() > 0 ? "Updated " + Qt.formatTime(root.updatedAt, "HH:mm") : "Loading…"
              color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.35)
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        Text {
          visible: root.errorText !== ""
          text: root.errorText
          color: root.bar ? root.bar.urgent : Color.urgent
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Text {
          width: parent.width
          text: "Click to close · middle/right-click to refresh"
          color: Qt.darker(root.bar ? root.bar.foreground : Color.foreground, 1.5)
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.caption
          horizontalAlignment: Text.AlignHCenter
        }
      }
    }
  }
}
