// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON

extension LiquidTemplateContract {
    /// The declared inputs as a JSON Schema (Draft 2020-12) object schema.
    ///
    /// Each parameter becomes a property with its type, summary and default;
    /// required parameters are listed in `required`. A named type with a schema in
    /// `namedTypes` is embedded under `$defs` and referenced; one without stays
    /// unconstrained. Other properties are allowed, because a template may read
    /// globals the contract does not declare.
    /// - Parameter namedTypes: JSON Schemas for named parameter types.
    /// - Returns: The schema.
    public func jsonSchema(namedTypes: [String: JSON] = [:]) throws -> JSON {
        var definitions: [JSONMember] = []
        var defined: Set<String> = []
        func schema(_ type: LiquidContractType?) throws -> JSON {
            guard let type else { return .object(try JSONObject()) }
            switch type {
            case .string: return try object(["type": .string("string")])
            case .number: return try object(["type": .string("number")])
            case .boolean: return try object(["type": .string("boolean")])
            case .object: return try object(["type": .string("object")])
            case .array(let element): return try object(["type": .string("array"), "items": try schema(element)])
            case .named(let name):
                guard let target = namedTypes[name] else { return .object(try JSONObject()) }
                if defined.insert(name).inserted { definitions.append(JSONMember(name, value: target)) }
                return try object(["$ref": .string("#/$defs/" + escape(name))])
            }
        }
        var properties: [JSONMember] = []
        for parameter in parameters {
            var members = try schema(parameter.type).objectValue.map { Array($0.members) } ?? []
            if let summary = parameter.summary { members.append(JSONMember("description", value: .string(summary))) }
            if let value = parameter.defaultValue { members.append(JSONMember("default", value: try JSON(value))) }
            properties.append(JSONMember(parameter.name, value: .object(try JSONObject(members: members))))
        }
        var members: [JSONMember] = [
            JSONMember("$schema", value: .string("https://json-schema.org/draft/2020-12/schema")),
            JSONMember("type", value: .string("object"))
        ]
        if let summary { members.append(JSONMember("description", value: .string(summary))) }
        members.append(JSONMember("properties", value: .object(try JSONObject(members: properties))))
        let required = parameters.filter(\.isRequired).map { JSON.string($0.name) }
        if !required.isEmpty { members.append(JSONMember("required", value: .array(required))) }
        if !definitions.isEmpty { members.append(JSONMember("$defs", value: .object(try JSONObject(members: definitions)))) }
        return .object(try JSONObject(members: members))
    }
}

private func object(_ pairs: KeyValuePairs<String, JSON>) throws -> JSON {
    .object(try JSONObject(members: pairs.map { JSONMember($0.key, value: $0.value) }))
}

/// JSON Pointer token escaping (RFC 6901).
private func escape(_ token: String) -> String {
    token.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
}
