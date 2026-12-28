// SPDX-License-Identifier: Apache-2.0
// The runnable examples of the documentation site. Each example runs in its own
// folder under Gallery/; the site shows the code between `// site:begin` and
// `// site:end` and the exact stdout, which must equal Expected/<example>.txt.
import Foundation
import Liquid

// site:begin helpers
/// Reads a UTF-8 file next to the example.
func read(_ file: String) throws -> String {
    try String(contentsOfFile: file, encoding: .utf8)
}

/// Reads a JSON object as a typed Liquid context: integers stay Int64,
/// decimals become Double, object member order is preserved.
func context(_ file: String) throws -> LiquidObject {
    guard case .object(let object) = try LiquidValue(parsing: read(file)) else {
        throw LiquidError.invalidValue("\(file) must hold a JSON object")
    }
    return object
}

/// Parses every `*.liquid` file of a folder once, keyed by its name without extension.
func partials(in folder: String) throws -> [String: LiquidTemplate] {
    var templates: [String: LiquidTemplate] = [:]
    for file in try FileManager.default.contentsOfDirectory(atPath: folder).sorted() where file.hasSuffix(".liquid") {
        templates[String(file.dropLast(7))] = try LiquidTemplate(read(folder + "/" + file))
    }
    return templates
}
// site:end helpers

let example = CommandLine.arguments.dropFirst().first ?? ""
switch example {
case "order-confirmation":
    // site:begin order-confirmation
    let engine = LiquidEngine()
    let template = try LiquidTemplate(read("order.liquid"))   // parsed and validated once

    for customer in ["ada.json", "grace.json"] {
        let output = try await engine.render(template, context: context(customer))
        print(output)
    }
    // site:end order-confirmation

case "filters-and-loops":
    // site:begin filters-and-loops
    let engine = LiquidEngine()
    let catalogue = try LiquidTemplate(read("catalogue.liquid"))
    print(try await engine.render(catalogue, context: context("products.json")))
    // site:end filters-and-loops

case "control-flow":
    // site:begin control-flow
    let engine = LiquidEngine()
    let template = try LiquidTemplate(read("shipment.liquid"))
    print(try await engine.render(template, context: context("customer.json")))
    // site:end control-flow

case "partials":
    // site:begin partials
    let engine = LiquidEngine()
    let invoice = try LiquidTemplate(read("invoice.liquid"))
    let output = try await engine.render(invoice, context: context("invoice.json"),
                                         templates: partials(in: "partials"))
    print(output)
    // site:end partials

case "dependencies":
    // site:begin dependencies
    let engine = LiquidEngine()
    let page = try LiquidTemplate(read("page.liquid"))
    let bundle = try partials(in: "partials")

    // Reads the templates only: no context, no filters, no rendering.
    let report = try engine.inspectDependencies(page, templates: bundle)
    for edge in report.edges {
        print("\(edge.origin) → \(edge.requestedName): \(edge.resolvedName ?? "missing")")
    }
    print("Variables of the page:", report.nodes[0].inspection.variableRoots)
    print("Missing partials:", report.missingReferences.map(\.requestedName))
    print("Cycles:", report.cycles.count, "· dynamic partial names:", report.dynamicReferences.count)
    // site:end dependencies

case "missing-partial":
    // site:begin missing-partial
    let engine = LiquidEngine()
    let page = try LiquidTemplate(read("page.liquid"))
    let product = try context("product.json")

    // Lax rendering keeps going, like Shopify Liquid, and reports what failed.
    let recovered = try await engine.renderReport(page, context: product, options: .init(policy: .recover))
    print(recovered.output)
    for issue in recovered.diagnostics {
        print("diagnostic:", issue.message)
    }

    // Plain rendering stops at the first failure instead.
    do {
        _ = try await engine.render(page, context: product)
    } catch {
        print("render failed:", error)
    }
    // site:end missing-partial

case "limits-and-metrics":
    // site:begin limits-and-metrics
    let report = try LiquidTemplate(read("report.liquid"))
    let rows = try context("rows.json")

    // Every render is bounded; these are deliberately small limits.
    let roomy = LiquidEngine(limits: LiquidLimits(outputBytes: 4_096, loopIterations: 100))
    let measured = try await roomy.renderReport(report, context: rows, options: .init(collectMetrics: true))
    print(measured.output, terminator: "")
    let metrics = measured.metrics!
    print("output bytes: \(metrics.outputBytes), loop iterations: \(metrics.loopIterations),",
          "render steps: \(metrics.renderSteps), admitted values: \(metrics.admittedValues)")

    let tight = LiquidEngine(limits: LiquidLimits(outputBytes: 4_096, loopIterations: 2))
    do {
        _ = try await tight.render(report, context: rows)
    } catch let error as LiquidError {
        print("stopped:", error)
    }
    // site:end limits-and-metrics

case "blog-page":
    // site:begin blog-page
    // A server parses its templates once at startup and keeps them; LiquidTemplate is Sendable.
    let engine = LiquidEngine()
    let layout = try LiquidTemplate(read("layout.liquid"))
    let index = try LiquidTemplate(read("index.liquid"))
    let cards = try partials(in: "partials")
    let data = try context("site.json")

    // Render the page body, then hand it to the layout as `content`.
    let body = try await engine.render(index, context: data, templates: cards)
    let page = try await engine.render(layout, context: LiquidObject(data.entries + [
        .init("page_title", "Latest posts"),
        .init("content", .string(body)),
    ]))
    print(page)
    // site:end blog-page

case "welcome-email":
    // site:begin welcome-email
    // Application models become the context through Encodable; no dictionaries by hand.
    struct User: Encodable {
        let id: String
        let firstName: String
        let company: String?   // nil is left out, so `unless user.company` is true
        let teams: [String]
        enum CodingKeys: String, CodingKey { case id, firstName = "first_name", company, teams }
    }
    struct Plan: Encodable {
        let name: String
        let trialDays: Int
        let monthlyPrice: Double
        let currency: String
        enum CodingKeys: String, CodingKey {
            case name, trialDays = "trial_days", monthlyPrice = "monthly_price", currency
        }
    }

    let engine = LiquidEngine()
    let subject = try LiquidTemplate(read("subject.liquid"))
    let text = try LiquidTemplate(read("text.liquid"))
    let html = try LiquidTemplate(read("html.liquid"))

    let user = User(id: "u 42", firstName: "Grace", company: nil, teams: ["Docs", "R&D"])
    let plan = Plan(name: "Team", trialDays: 14, monthlyPrice: 29.0, currency: "EUR")
    let message: LiquidObject = [
        "user": try LiquidValue(encoding: user),
        "plan": try LiquidValue(encoding: plan),
        "product": ["name": "Inkwell", "url": "https://example.com"],
    ]

    // One context, three parts of the same message: subject line, plain text and HTML.
    print("Subject:", try await engine.render(subject, context: message), terminator: "")
    print("--- text/plain")
    print(try await engine.render(text, context: message), terminator: "")
    print("--- text/html")
    print(try await engine.render(html, context: message), terminator: "")
    // site:end welcome-email

default:
    FileHandle.standardError.write(Data("Unknown example \(example)\n".utf8))
    exit(64)
}
