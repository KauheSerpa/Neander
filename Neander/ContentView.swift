import SwiftUI
import Combine

struct CPUFlags {
    var n: Bool = false
    var z: Bool = false
}

enum Instruction: UInt8, CaseIterable {
    case nop = 0x00
    case sta = 0x10
    case lda = 0x20
    case add = 0x30
    case orr = 0x40
    case and = 0x50
    case not = 0x60
    case jmp = 0x80
    case jn  = 0x90
    case jz  = 0xA0
    case hlt = 0xF0

    var mnemonic: String {
        switch self {
        case .nop: return "NOP"
        case .sta: return "STA"
        case .lda: return "LDA"
        case .add: return "ADD"
        case .orr: return "OR"
        case .and: return "AND"
        case .not: return "NOT"
        case .jmp: return "JMP"
        case .jn:  return "JN"
        case .jz:  return "JZ"
        case .hlt: return "HLT"
        }
    }

    var needsOperand: Bool {
        switch self {
        case .nop, .not, .hlt:
            return false
        default:
            return true
        }
    }
}

enum NumberFormat: String, CaseIterable, Identifiable {
    case hex = "Hex"
    case decimal = "Decimal"

    var id: String { rawValue }
}

enum EditableRegister: String, CaseIterable, Identifiable {
    case acc = "ACC"
    case pc = "PC"
    case ri = "RI"
    case rem = "REM"
    case rdm = "RDM"

    var id: String { rawValue }
}

struct DecodedInstruction: Identifiable {
    let id = UUID()
    let address: UInt8
    let opcode: UInt8
    let instruction: Instruction?
    let operand: UInt8?
    let size: Int
    let text: String
}

struct ExecutionSnapshot: Identifiable {
    let id = UUID()
    let stepNumber: Int
    let description: String
    let pcBefore: UInt8
    let pcAfter: UInt8
    let accBefore: UInt8
    let accAfter: UInt8
}

struct Breakpoint: Hashable {
    let address: UInt8
}

final class NeanderMachine: ObservableObject {
    @Published var memory: [UInt8] = Array(repeating: 0, count: 256)
    @Published var pc: UInt8 = 0
    @Published var acc: UInt8 = 0
    @Published var ri: UInt8 = 0
    @Published var rem: UInt8 = 0
    @Published var rdm: UInt8 = 0
    @Published var flags: CPUFlags = CPUFlags()
    @Published var halted: Bool = false
    @Published var log: [String] = []
    @Published var cycleDescription: String = "Pronto"
    @Published var lastSnapshot: ExecutionSnapshot? = nil

    var breakpoints: Set<Breakpoint> = []
    private(set) var executedSteps: Int = 0
    private(set) var memoryAccesses: Int = 0

    func reset(clearMemory: Bool = false) {
        pc = 0
        acc = 0
        ri = 0
        rem = 0
        rdm = 0
        flags = CPUFlags()
        halted = false
        executedSteps = 0
        memoryAccesses = 0
        cycleDescription = "CPU reiniciada"
        lastSnapshot = nil
        log.removeAll()

        if clearMemory {
            memory = Array(repeating: 0, count: 256)
        }

        appendLog("RESET executado")
    }

    func load(bytes: [UInt8], at start: UInt8 = 0) {
        let startIndex = Int(start)
        for (offset, byte) in bytes.enumerated() where startIndex + offset < 256 {
            memory[startIndex + offset] = byte
        }
        appendLog("Programa carregado em 0x\(hex(start))")
    }

    func write(_ value: UInt8, at address: UInt8) {
        memory[Int(address)] = value
        memoryAccesses += 1
    }

    func read(_ address: UInt8) -> UInt8 {
        memoryAccesses += 1
        return memory[Int(address)]
    }

    func rawMemoryValue(_ address: UInt8) -> UInt8 {
        memory[Int(address)]
    }

    func toggleBreakpoint(_ address: UInt8) {
        let bp = Breakpoint(address: address)
        if breakpoints.contains(bp) {
            breakpoints.remove(bp)
            appendLog("Breakpoint removido em 0x\(hex(address))")
        } else {
            breakpoints.insert(bp)
            appendLog("Breakpoint adicionado em 0x\(hex(address))")
        }
    }

    func hasBreakpoint(_ address: UInt8) -> Bool {
        breakpoints.contains(Breakpoint(address: address))
    }

    @discardableResult
    func step() -> Bool {
        guard !halted else {
            appendLog("CPU já está parada (HLT).")
            cycleDescription = "CPU parada"
            return false
        }

        let pcBefore = pc
        let accBefore = acc

        rem = pc
        rdm = read(pc)
        ri = rdm
        cycleDescription = "Busca do opcode em 0x\(hex(pc))"

        guard let instruction = Instruction(rawValue: ri & 0xF0) ?? Instruction(rawValue: ri) else {
            appendLog("Instrução inválida em 0x\(hex(pc)): 0x\(hex(ri))")
            halted = true
            cycleDescription = "Instrução inválida"
            return false
        }

        let startPC = pc
        pc &+= 1

        var operand: UInt8 = 0
        if instruction.needsOperand {
            rem = pc
            operand = read(pc)
            rdm = operand
            pc &+= 1
        }

        let description = instruction.needsOperand ? "\(instruction.mnemonic) \(hex(operand))" : instruction.mnemonic

        switch instruction {
        case .nop:
            appendLog("0x\(hex(startPC)): NOP")
            cycleDescription = "NOP"
        case .sta:
            write(acc, at: operand)
            appendLog("0x\(hex(startPC)): STA 0x\(hex(operand))")
            cycleDescription = "ACC armazenado"
        case .lda:
            acc = read(operand)
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): LDA 0x\(hex(operand))")
            cycleDescription = "ACC carregado"
        case .add:
            let value = read(operand)
            acc = acc &+ value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): ADD 0x\(hex(operand))")
            cycleDescription = "Soma executada"
        case .orr:
            let value = read(operand)
            acc = acc | value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): OR 0x\(hex(operand))")
            cycleDescription = "OR executado"
        case .and:
            let value = read(operand)
            acc = acc & value
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): AND 0x\(hex(operand))")
            cycleDescription = "AND executado"
        case .not:
            acc = ~acc
            updateFlags(acc)
            appendLog("0x\(hex(startPC)): NOT")
            cycleDescription = "NOT executado"
        case .jmp:
            pc = operand
            appendLog("0x\(hex(startPC)): JMP 0x\(hex(operand))")
            cycleDescription = "Salto incondicional"
        case .jn:
            if flags.n {
                pc = operand
                appendLog("0x\(hex(startPC)): JN 0x\(hex(operand)) (desvio)")
                cycleDescription = "Salto por N"
            } else {
                appendLog("0x\(hex(startPC)): JN 0x\(hex(operand)) (sem desvio)")
                cycleDescription = "JN sem salto"
            }
        case .jz:
            if flags.z {
                pc = operand
                appendLog("0x\(hex(startPC)): JZ 0x\(hex(operand)) (desvio)")
                cycleDescription = "Salto por Z"
            } else {
                appendLog("0x\(hex(startPC)): JZ 0x\(hex(operand)) (sem desvio)")
                cycleDescription = "JZ sem salto"
            }
        case .hlt:
            halted = true
            appendLog("0x\(hex(startPC)): HLT")
            cycleDescription = "Execução encerrada"
        }

        executedSteps += 1
        lastSnapshot = ExecutionSnapshot(stepNumber: executedSteps, description: description, pcBefore: pcBefore, pcAfter: pc, accBefore: accBefore, accAfter: acc)
        return true
    }

    func decodedInstruction(at address: UInt8) -> DecodedInstruction {
        let opcode = rawMemoryValue(address)
        let instruction = Instruction(rawValue: opcode & 0xF0) ?? Instruction(rawValue: opcode)

        if let instruction {
            if instruction.needsOperand {
                let operand = rawMemoryValue(address &+ 1)
                return DecodedInstruction(address: address, opcode: opcode, instruction: instruction, operand: operand, size: 2, text: "\(instruction.mnemonic) \(hex(operand))")
            } else {
                return DecodedInstruction(address: address, opcode: opcode, instruction: instruction, operand: nil, size: 1, text: instruction.mnemonic)
            }
        }

        return DecodedInstruction(address: address, opcode: opcode, instruction: nil, operand: nil, size: 1, text: "DB \(hex(opcode))")
    }

    func setRegister(_ register: EditableRegister, value: UInt8) {
        switch register {
        case .acc:
            acc = value
            updateFlags(acc)
        case .pc:
            pc = value
        case .ri:
            ri = value
        case .rem:
            rem = value
        case .rdm:
            rdm = value
        }
        appendLog("\(register.rawValue) := 0x\(hex(value))")
    }

    func registerValue(_ register: EditableRegister) -> UInt8 {
        switch register {
        case .acc: return acc
        case .pc: return pc
        case .ri: return ri
        case .rem: return rem
        case .rdm: return rdm
        }
    }

    private func updateFlags(_ value: UInt8) {
        flags = CPUFlags(n: (value & 0b1000_0000) != 0, z: value == 0)
    }

    private func appendLog(_ text: String) {
        log.insert(text, at: 0)
        if log.count > 500 { log = Array(log.prefix(500)) }
    }

    private func hex(_ value: UInt8) -> String { String(format: "%02X", value) }
}

struct AssemblyResult {
    let bytes: [UInt8]
    let listing: [String]
}

enum AssemblyError: LocalizedError {
    case invalidInstruction(String)
    case missingOperand(String)
    case invalidOperand(String)
    case duplicateLabel(String)
    case unknownLabel(String)
    case addressOverflow

    var errorDescription: String? {
        switch self {
        case .invalidInstruction(let line): return "Instrução inválida: \(line)"
        case .missingOperand(let line): return "Operando ausente: \(line)"
        case .invalidOperand(let line): return "Operando inválido: \(line)"
        case .duplicateLabel(let label): return "Rótulo duplicado: \(label)"
        case .unknownLabel(let label): return "Rótulo não encontrado: \(label)"
        case .addressOverflow: return "Programa excede 256 bytes."
        }
    }
}

struct NeanderAssembler {
    private static let map: [String: Instruction] = [
        "NOP": .nop, "STA": .sta, "LDA": .lda, "ADD": .add, "OR": .orr,
        "AND": .and, "NOT": .not, "JMP": .jmp, "JN": .jn, "JZ": .jz, "HLT": .hlt
    ]

    static func assemble(_ source: String) throws -> AssemblyResult {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var labels: [String: UInt8] = [:]
        var parsed: [(text: String, mnemonic: String?, operand: String?, address: Int)] = []
        var address = 0

        for raw in lines {
            let cleaned = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty { continue }

            var current = cleaned
            if let range = current.range(of: ":") {
                let label = String(current[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !label.isEmpty {
                    if labels[label] != nil { throw AssemblyError.duplicateLabel(label) }
                    labels[label] = UInt8(address)
                }
                current = String(current[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if current.isEmpty { continue }
            }

            let parts = current.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            let mnemonic = parts.first?.uppercased()
            let operand = parts.count > 1 ? parts.dropFirst().joined(separator: " ") : nil
            parsed.append((current, mnemonic, operand, address))

            if let mnemonic {
                guard let instruction = map[mnemonic] else { throw AssemblyError.invalidInstruction(current) }
                address += instruction.needsOperand ? 2 : 1
                if address > 256 { throw AssemblyError.addressOverflow }
            }
        }

        var bytes: [UInt8] = []
        var listing: [String] = []

        for item in parsed {
            guard let mnemonic = item.mnemonic, let instruction = map[mnemonic] else {
                throw AssemblyError.invalidInstruction(item.text)
            }
            bytes.append(instruction.rawValue)
            if instruction.needsOperand {
                guard let operandText = item.operand else { throw AssemblyError.missingOperand(item.text) }
                let operand = try resolveOperand(operandText, labels: labels)
                bytes.append(operand)
                listing.append(String(format: "%02X", item.address) + ": " + mnemonic + " " + operandText)
            } else {
                listing.append(String(format: "%02X", item.address) + ": " + mnemonic)
            }
        }

        return AssemblyResult(bytes: bytes, listing: listing)
    }

    private static func stripComment(_ line: String) -> String {
        if let index = line.firstIndex(of: ";") { return String(line[..<index]) }
        return line
    }

    private static func resolveOperand(_ text: String, labels: [String: UInt8]) throws -> UInt8 {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("0x") || cleaned.hasPrefix("0X") {
            guard let value = UInt8(cleaned.dropFirst(2), radix: 16) else { throw AssemblyError.invalidOperand(cleaned) }
            return value
        }
        if cleaned.hasPrefix("$") {
            guard let value = UInt8(cleaned.dropFirst(), radix: 16) else { throw AssemblyError.invalidOperand(cleaned) }
            return value
        }
        if let value = UInt8(cleaned) { return value }
        if let label = labels[cleaned] { return label }
        throw AssemblyError.unknownLabel(cleaned)
    }
}

final class NeanderViewModel: ObservableObject {
    @Published var machine = NeanderMachine()
    @Published var sourceCode: String = ""
    @Published var listing: [String] = []
    @Published var assemblerMessage: String = ""
    @Published var selectedAddress: Int = 0
    @Published var selectedInstructionAddress: Int = 0
    @Published var selectedFormat: NumberFormat = .hex
    @Published var memoryEditAddress: String = "00"
    @Published var memoryEditValue: String = "00"
    @Published var breakpointAddressText: String = "00"
    @Published var registerEditValue: String = "00"
    @Published var selectedRegister: EditableRegister = .acc
    @Published var isRunning: Bool = false
    @Published var inlineEditingMemoryAddress: Int? = nil
    @Published var inlineMemoryEditText: String = ""
    @Published var inlineEditingInstructionAddress: Int? = nil
    @Published var inlineInstructionEditText: String = ""
    @Published var inlineEditingRegister: EditableRegister? = nil
    @Published var inlineRegisterEditText: String = ""

    private var runTimer: AnyCancellable?

    init() {
        loadDefaultProgram()
        syncSelectionFromAddress(0)
        syncRegisterEditor()
    }

    deinit { stopRunning() }

    func loadDefaultProgram() {
        stopRunning()
        sourceCode = """
; Soma MEM[80] + MEM[81] e guarda em FF
        LDA 0x80
        ADD 0x81
        JZ 0x0F
        STA 0xFF
        JMP 0x02
        NOP
        NOP
        NOP
        NOP
        HLT
"""
        assembleAndLoad()
        machine.write(0x0A, at: 0x80)
        machine.write(0xFF, at: 0x81)
        machine.write(0x1E, at: 0x82)
        machine.write(0x28, at: 0x83)
        machine.write(0x32, at: 0x84)
        machine.write(0x00, at: 0x85)
        selectMemoryAddress(0)
    }

    func assembleAndLoad() {
        stopRunning()
        do {
            let result = try NeanderAssembler.assemble(sourceCode)
            let oldMemory = machine.memory
            machine.reset(clearMemory: true)
            machine.load(bytes: result.bytes, at: 0)
            if result.bytes.count < 256 {
                for i in result.bytes.count..<256 { machine.memory[i] = oldMemory[i] }
            }
            listing = result.listing
            assemblerMessage = "Montagem concluída."
            selectMemoryAddress(Int(machine.pc))
            syncRegisterEditor()
        } catch {
            assemblerMessage = error.localizedDescription
            listing = []
        }
    }

    func step() {
        stopRunning()
        _ = machine.step()
        selectMemoryAddress(Int(machine.rem))
        selectedInstructionAddress = Int(machine.pc)
        syncRegisterEditor()
    }

    func toggleRunStop() { isRunning ? stopRunning() : startRunning() }

    func startRunning() {
        guard !machine.halted else {
            assemblerMessage = "CPU parada em HLT. Use Reset ou Recarregar."
            return
        }
        isRunning = true
        assemblerMessage = "Execução contínua iniciada."
        runTimer = Timer.publish(every: 0.18, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                if self.machine.halted {
                    self.stopRunning(message: "Execução finalizada em HLT.")
                    return
                }
                if self.machine.hasBreakpoint(self.machine.pc) && self.machine.executedSteps > 0 {
                    self.stopRunning(message: "Pausado em breakpoint \(self.byteText(self.machine.pc)).")
                    return
                }
                let executed = self.machine.step()
                self.selectMemoryAddress(Int(self.machine.rem))
                self.selectedInstructionAddress = Int(self.machine.pc)
                self.syncRegisterEditor()
                if !executed { self.stopRunning(message: "Execução interrompida.") }
            }
    }

    func stopRunning(message: String? = nil) {
        runTimer?.cancel()
        runTimer = nil
        isRunning = false
        if let message { assemblerMessage = message }
    }

    func resetCPU() {
        stopRunning()
        machine.reset(clearMemory: false)
        assemblerMessage = "CPU reiniciada."
        selectMemoryAddress(Int(machine.pc))
        syncRegisterEditor()
    }

    func selectMemoryAddress(_ address: Int) {
        let safe = max(0, min(255, address))
        selectedAddress = safe
        selectedInstructionAddress = safe
        syncSelectionFromAddress(safe)
    }

    func beginInlineMemoryEdit(at address: Int) {
        let safe = max(0, min(255, address))
        selectMemoryAddress(safe)
        inlineEditingMemoryAddress = safe
        inlineMemoryEditText = byteText(UInt8(machine.memory[safe]))
    }

    func commitInlineMemoryEdit() {
        guard let address = inlineEditingMemoryAddress else { return }
        guard let value = parseInputByte(normalizeInput(inlineMemoryEditText)) else {
            assemblerMessage = "Valor inline inválido."
            return
        }
        machine.write(value, at: UInt8(address))
        syncSelectionFromAddress(address)
        assemblerMessage = "MEM[\(byteText(UInt8(address)))] = \(byteText(value))"
        inlineEditingMemoryAddress = nil
    }

    func cancelInlineMemoryEdit() {
        inlineEditingMemoryAddress = nil
        inlineMemoryEditText = ""
    }

    func beginInlineInstructionEdit(at address: Int) {
        let safe = max(0, min(255, address))
        selectInstructionAddress(safe)
        inlineEditingInstructionAddress = safe
        inlineInstructionEditText = byteText(machine.rawMemoryValue(UInt8(safe)))
    }

    func commitInlineInstructionEdit() {
        guard let address = inlineEditingInstructionAddress else { return }
        guard let value = parseInputByte(normalizeInput(inlineInstructionEditText)) else {
            assemblerMessage = "Opcode inline inválido."
            return
        }
        machine.write(value, at: UInt8(address))
        assemblerMessage = "MEM[\(byteText(UInt8(address)))] = \(byteText(value))"
        inlineEditingInstructionAddress = nil
    }

    func cancelInlineInstructionEdit() {
        inlineEditingInstructionAddress = nil
        inlineInstructionEditText = ""
    }

    func beginInlineRegisterEdit(_ register: EditableRegister) {
        selectRegister(register)
        inlineEditingRegister = register
        inlineRegisterEditText = byteText(machine.registerValue(register))
    }

    func commitInlineRegisterEdit() {
        guard let register = inlineEditingRegister else { return }
        guard let value = parseInputByte(normalizeInput(inlineRegisterEditText)) else {
            assemblerMessage = "Valor do registrador inline inválido."
            return
        }
        machine.setRegister(register, value: value)
        if register == .pc || register == .rem {
            selectMemoryAddress(Int(value))
        }
        syncRegisterEditor()
        assemblerMessage = "\(register.rawValue) atualizado para \(byteText(value))."
        inlineEditingRegister = nil
    }

    func cancelInlineRegisterEdit() {
        inlineEditingRegister = nil
        inlineRegisterEditText = ""
    }

    func selectInstructionAddress(_ address: Int) {
        let safe = max(0, min(255, address))
        selectedInstructionAddress = safe
        selectMemoryAddress(safe)
    }

    func incrementSelectedAddress() { selectMemoryAddress(selectedAddress + 1) }
    func decrementSelectedAddress() { selectMemoryAddress(selectedAddress - 1) }

    func writeMemoryFromEditor() {
        guard let address = parseInputByte(normalizeInput(memoryEditAddress)) else {
            assemblerMessage = "Endereço inválido."
            return
        }
        guard let value = parseInputByte(normalizeInput(memoryEditValue)) else {
            assemblerMessage = "Valor inválido."
            return
        }
        machine.write(value, at: address)
        selectedAddress = Int(address)
        syncSelectionFromAddress(Int(address))
        assemblerMessage = "MEM[\(byteText(address))] = \(byteText(value))"
    }

    func quickSetMemory(_ value: UInt8, at address: Int) {
        let safe = UInt8(max(0, min(255, address)))
        machine.write(value, at: safe)
        selectMemoryAddress(Int(safe))
        assemblerMessage = "MEM[\(byteText(safe))] = \(byteText(value))"
    }

    func incrementSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(machine.rawMemoryValue(address) &+ 1, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Valor incrementado em \(byteText(address))."
    }

    func decrementSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(machine.rawMemoryValue(address) &- 1, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Valor decrementado em \(byteText(address))."
    }

    func clearSelectedValue() {
        let address = UInt8(selectedAddress)
        machine.write(0, at: address)
        syncSelectionFromAddress(selectedAddress)
        assemblerMessage = "Célula \(byteText(address)) zerada."
    }

    func toggleBreakpointFromEditor() {
        guard let address = parseInputByte(normalizeInput(breakpointAddressText)) else {
            assemblerMessage = "Breakpoint inválido."
            return
        }
        machine.toggleBreakpoint(address)
        breakpointAddressText = byteText(address)
        assemblerMessage = "Breakpoint atualizado em \(byteText(address))"
    }

    func toggleBreakpointAtSelection() {
        let address = UInt8(selectedAddress)
        machine.toggleBreakpoint(address)
        breakpointAddressText = byteText(address)
        assemblerMessage = "Breakpoint atualizado em \(byteText(address))"
    }

    func selectRegister(_ register: EditableRegister) {
        selectedRegister = register
        syncRegisterEditor()
    }

    func applyRegisterEdit() {
        guard let value = parseInputByte(normalizeInput(registerEditValue)) else {
            assemblerMessage = "Valor do registrador inválido."
            return
        }
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem {
            selectMemoryAddress(Int(value))
        }
        syncRegisterEditor()
        assemblerMessage = "\(selectedRegister.rawValue) atualizado para \(byteText(value))."
    }

    func incrementRegister() {
        let value = machine.registerValue(selectedRegister) &+ 1
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem { selectMemoryAddress(Int(value)) }
        syncRegisterEditor()
    }

    func decrementRegister() {
        let value = machine.registerValue(selectedRegister) &- 1
        machine.setRegister(selectedRegister, value: value)
        if selectedRegister == .pc || selectedRegister == .rem { selectMemoryAddress(Int(value)) }
        syncRegisterEditor()
    }

    func formatByte(_ value: UInt8) -> String {
        switch selectedFormat {
        case .hex: return String(format: "%02X", value)
        case .decimal: return "\(value)"
        }
    }

    func byteText(_ value: UInt8) -> String { String(format: "%02X", value) }

    private func syncSelectionFromAddress(_ address: Int) {
        let safe = UInt8(max(0, min(255, address)))
        memoryEditAddress = byteText(safe)
        memoryEditValue = byteText(machine.rawMemoryValue(safe))
        breakpointAddressText = byteText(safe)
    }

    private func syncRegisterEditor() {
        registerEditValue = byteText(machine.registerValue(selectedRegister))
        if let reg = inlineEditingRegister {
            inlineRegisterEditText = byteText(machine.registerValue(reg))
        }
    }

    private func normalizeInput(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
    }

    private func parseInputByte(_ text: String) -> UInt8? {
        if let value = UInt8(text, radix: 16) { return value }
        if let value = UInt8(text) { return value }
        return nil
    }
}

struct ContentView: View {
    @State private var showHelpSheet = false
    @StateObject private var vm = NeanderViewModel()

    var body: some View {
        ZStack {
            Color(red: 0.92, green: 0.92, blue: 0.92).ignoresSafeArea()
            VStack(spacing: 18) {
                topClassicPanel
                bottomLogPanel
            }
            .padding(16)
        }
        .preferredColorScheme(.light)
    }

    private var topClassicPanel: some View {
        HStack(alignment: .top, spacing: 18) {
            instructionList
            centerControlPanel
            memoryList
        }
        .overlay(alignment: .topTrailing) {
            Button {
                showHelpSheet = true
            } label: {
                Image(systemName: "questionmark.circle.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(.red)
                    .padding(6)
                    .background(Color.white.opacity(0.9))
                    .clipShape(Circle())
                    .shadow(radius: 2)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .padding(.trailing, 6)
            .help("Como usar o simulador")
        }
        .sheet(isPresented: $showHelpSheet) {
            HelpGuideView()
        }
    }

    private var instructionList: some View {
        let allAddresses = Array(0...255)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(allAddresses, id: \.self) { rawAddress in
                    let address = UInt8(rawAddress)
                    let opcode = vm.machine.rawMemoryValue(address)
                    let decoded = vm.machine.decodedInstruction(at: address)
                    let isCurrent = Int(vm.machine.pc) == rawAddress
                    let isSelected = vm.selectedInstructionAddress == rawAddress
                    let isBreakpoint = vm.machine.hasBreakpoint(address)
                    let isEditing = vm.inlineEditingInstructionAddress == rawAddress

                    HStack(spacing: 8) {
                        Text(isCurrent ? "➜" : (isBreakpoint ? "●" : " "))
                            .frame(width: 18, alignment: .leading)
                            .foregroundColor(isBreakpoint ? .red : .primary)

                        Text(vm.byteText(address) + ":")
                            .frame(width: 34, alignment: .leading)

                        if isEditing {
                            TextField("00", text: $vm.inlineInstructionEditText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 56)
                                .font(.system(size: 14, design: .monospaced))
                                .onSubmit { vm.commitInlineInstructionEdit() }
                        } else {
                            Text(vm.byteText(opcode))
                                .frame(width: 28, alignment: .leading)
                                .onTapGesture(count: 2) {
                                    vm.beginInlineInstructionEdit(at: rawAddress)
                                }
                        }

                        Text(decoded.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 15, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(isCurrent ? Color(red: 0.70, green: 0.85, blue: 0.68) : (isSelected ? Color.blue.opacity(0.15) : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        vm.selectInstructionAddress(rawAddress)
                    }
                    .contextMenu {
                        Button("Selecionar endereço") { vm.selectInstructionAddress(rawAddress) }
                        Button("Editar opcode") { vm.beginInlineInstructionEdit(at: rawAddress) }
                        Button(isBreakpoint ? "Remover breakpoint" : "Adicionar breakpoint") {
                            vm.selectInstructionAddress(rawAddress)
                            vm.toggleBreakpointAtSelection()
                        }
                    }
                }
            }
            .padding(6)
        }
        .frame(width: 270, height: 500)
        .background(classicPanelColor)
        .overlay(classicBorder)
    }

    private var centerControlPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            interactiveRegisterRow(.acc)
            interactiveRegisterRow(.pc)
            interactiveRegisterRow(.ri)
            interactiveRegisterRow(.rem)
            interactiveRegisterRow(.rdm)

            HStack(spacing: 18) {
                Label("Flag N", systemImage: vm.machine.flags.n ? "checkmark.square.fill" : "square")
                    .foregroundColor(.blue)
                    .font(classicFont())
                Label("Flag Z", systemImage: vm.machine.flags.z ? "checkmark.square.fill" : "square")
                    .foregroundColor(.blue)
                    .font(classicFont())
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Editor do registrador")
                    .font(classicFont())
                HStack(spacing: 8) {
                    Picker("", selection: $vm.selectedRegister) {
                        ForEach(EditableRegister.allCases) { reg in
                            Text(reg.rawValue).tag(reg)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 90)
                    .onChange(of: vm.selectedRegister) { _, newValue in
                        vm.selectRegister(newValue)
                    }

                    TextField("00", text: $vm.registerEditValue)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)

                    classicButton("Aplicar") { vm.applyRegisterEdit() }
                    classicButton("+1") { vm.incrementRegister() }
                    classicButton("-1") { vm.decrementRegister() }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Instruções: \(vm.machine.lastSnapshot?.stepNumber ?? 0)")
                Text("Acessos: \(vm.machine.memoryAccesses)")
                Text("Selecionado: \(String(format: "%02X", vm.selectedAddress))")
                Text(vm.machine.cycleDescription)
                    .foregroundColor(.gray)
            }
            .font(classicFont())

            HStack(spacing: 8) {
                classicButton(vm.selectedFormat == .hex ? "Hex" : "Dec") {
                    vm.selectedFormat = vm.selectedFormat == .hex ? .decimal : .hex
                }
                classicButton("Reset") { vm.resetCPU() }
                classicButton("1-Step") { vm.step() }
                classicButton(vm.isRunning ? "Stop" : "Run") { vm.toggleRunStop() }
            }

            HStack(spacing: 8) {
                classicButton("Addr -") { vm.decrementSelectedAddress() }
                classicButton("Addr +") { vm.incrementSelectedAddress() }
                classicButton("BP Sel") { vm.toggleBreakpointAtSelection() }
            }

            Divider().background(Color.black)

            Text("Editar Memória")
                .font(classicFont())
            HStack(spacing: 8) {
                Text("End:").font(classicFont())
                TextField("00", text: $vm.memoryEditAddress)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 55)
                Text("Val:").font(classicFont())
                TextField("00", text: $vm.memoryEditValue)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 55)
                classicButton("Gravar") { vm.writeMemoryFromEditor() }
            }

            HStack(spacing: 8) {
                classicButton("+1") { vm.incrementSelectedValue() }
                classicButton("-1") { vm.decrementSelectedValue() }
                classicButton("Zero") { vm.clearSelectedValue() }
            }

            HStack(spacing: 8) {
                Text("Breakpoint:").font(classicFont())
                TextField("00", text: $vm.breakpointAddressText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 55)
                classicButton("Toggle") { vm.toggleBreakpointFromEditor() }
            }

            HStack(spacing: 18) {
                classicButton("Recarregar") { vm.loadDefaultProgram() }
                classicButton("Ajuda") {
                    vm.machine.log.insert("Clique nos números da memória ou dos registradores para selecionar e editar.", at: 0)
                }
            }

            if !vm.assemblerMessage.isEmpty {
                Text(vm.assemblerMessage)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.gray)
                    .lineLimit(3)
            }
        }
        .frame(width: 380, height: 500, alignment: .topLeading)
    }

    private func interactiveRegisterRow(_ register: EditableRegister) -> some View {
        let value = vm.machine.registerValue(register)
        let isSelected = vm.selectedRegister == register
        let isEditing = vm.inlineEditingRegister == register
        return HStack(spacing: 10) {
            Text(register.rawValue + ":")
                .font(classicFont())
                .frame(width: 44, alignment: .leading)

            Group {
                if isEditing {
                    TextField("00", text: $vm.inlineRegisterEditText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 17, design: .monospaced))
                        .frame(width: 74)
                        .onSubmit { vm.commitInlineRegisterEdit() }
                } else {
                    Text(vm.formatByte(value))
                        .font(.system(size: 17, design: .monospaced))
                        .frame(width: 66, height: 32)
                        .background(isSelected ? Color.blue.opacity(0.18) : Color(red: 0.96, green: 0.96, blue: 0.96))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(isSelected ? Color.blue : Color.gray.opacity(0.45), lineWidth: 1))
                        .onTapGesture {
                            vm.selectRegister(register)
                        }
                        .onTapGesture(count: 2) {
                            vm.beginInlineRegisterEdit(register)
                        }
                }
            }

            classicButton("Sel") { vm.selectRegister(register) }
            classicButton("+1") {
                vm.selectRegister(register)
                vm.incrementRegister()
            }
            classicButton("-1") {
                vm.selectRegister(register)
                vm.decrementRegister()
            }
        }
    }

    private var memoryList: some View {
        let visibleRange = Array(0...255)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(visibleRange, id: \.self) { rawAddress in
                    let address = UInt8(rawAddress)
                    let value = vm.machine.memory[rawAddress]
                    let isSelected = vm.selectedAddress == rawAddress
                    let isREM = Int(vm.machine.rem) == rawAddress
                    let isBreakpoint = vm.machine.hasBreakpoint(address)
                    let isEditing = vm.inlineEditingMemoryAddress == rawAddress

                    HStack(spacing: 8) {
                        Text(isBreakpoint ? "●" : " ")
                            .frame(width: 12)
                            .foregroundColor(.red)
                        Text(vm.byteText(address) + ":")
                            .frame(width: 34, alignment: .leading)
                        if isEditing {
                            TextField("00", text: $vm.inlineMemoryEditText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 68)
                                .font(.system(size: 15, design: .monospaced))
                                .onSubmit { vm.commitInlineMemoryEdit() }
                        } else {
                            Text(vm.formatByte(value))
                                .frame(width: 52, alignment: .leading)
                                .onTapGesture(count: 2) {
                                    vm.beginInlineMemoryEdit(at: rawAddress)
                                }
                        }
                    }
                    .font(.system(size: 15, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(isSelected ? Color.blue.opacity(0.18) : (isREM ? Color.yellow.opacity(0.15) : .clear))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        vm.selectMemoryAddress(rawAddress)
                    }
                    .contextMenu {
                        Button("Selecionar") { vm.selectMemoryAddress(rawAddress) }
                        Button("Editar inline") { vm.beginInlineMemoryEdit(at: rawAddress) }
                        Button("Incrementar") {
                            vm.selectMemoryAddress(rawAddress)
                            vm.incrementSelectedValue()
                        }
                        Button("Decrementar") {
                            vm.selectMemoryAddress(rawAddress)
                            vm.decrementSelectedValue()
                        }
                        Button("Zerar") {
                            vm.selectMemoryAddress(rawAddress)
                            vm.clearSelectedValue()
                        }
                        Button(isBreakpoint ? "Remover breakpoint" : "Adicionar breakpoint") {
                            vm.selectMemoryAddress(rawAddress)
                            vm.toggleBreakpointAtSelection()
                        }
                    }
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 190, height: 500)
        .background(classicPanelColor)
        .overlay(classicBorder)
    }

    private var bottomLogPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if vm.machine.log.isEmpty {
                    Text("Área de saída / log")
                        .font(.system(size: 14, design: .monospaced))
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(vm.machine.log.prefix(80).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 13, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190)
        .background(classicPanelColor)
        .overlay(classicBorder)
    }

    private func classicButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(minWidth: 40)
        }
        .font(.system(size: 12))
        .buttonStyle(.bordered)
        .tint(.gray)
    }

    private func classicFont() -> Font { .system(size: 15, design: .monospaced) }
    private var classicPanelColor: Color { Color(red: 0.95, green: 0.95, blue: 0.95) }
    private var classicBorder: some View { Rectangle().stroke(Color.black, lineWidth: 1) }
}

struct HelpGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var animateCard = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        helpSection(
                            title: "1. Entenda a tela",
                            lines: [
                                "Na coluna da esquerda ficam os endereços e instruções do programa.",
                                "No centro ficam os registradores, controles de execução e edição manual.",
                                "Na coluna da direita fica a memória completa da máquina."
                            ]
                        )

                        helpSection(
                            title: "2. Selecionar números",
                            lines: [
                                "Um clique em uma linha da memória seleciona aquele endereço.",
                                "Um clique em uma instrução seleciona o endereço correspondente.",
                                "Um clique em ACC, PC, RI, REM ou RDM seleciona o registrador."
                            ]
                        )

                        helpSection(
                            title: "3. Editar valores direto na tela",
                            lines: [
                                "Dê dois cliques em um valor da memória lateral para editar inline.",
                                "Dê dois cliques em um opcode da lista de instruções para editar inline.",
                                "Dê dois cliques em um registrador central para editar inline.",
                                "Depois de digitar o novo valor, pressione Enter para confirmar."
                            ]
                        )

                        helpSection(
                            title: "4. Editar pelos controles centrais",
                            lines: [
                                "Use End e Val para gravar um valor manual em um endereço de memória.",
                                "Use +1, -1 e Zero para alterar rapidamente a célula selecionada.",
                                "Use o editor de registrador para mudar ACC, PC, RI, REM ou RDM manualmente."
                            ]
                        )

                        helpSection(
                            title: "5. Executar o programa",
                            lines: [
                                "1-Step executa uma instrução por vez.",
                                "Run inicia a execução contínua.",
                                "Stop interrompe a execução contínua.",
                                "Reset reinicia a CPU sem apagar a memória carregada.",
                                "Recarregar monta novamente o programa padrão."
                            ]
                        )

                        helpSection(
                            title: "6. Breakpoints",
                            lines: [
                                "Selecione um endereço e use BP Sel para ativar ou remover breakpoint.",
                                "Ou digite um endereço no campo Breakpoint e clique em Toggle.",
                                "Quando a execução encontrar o breakpoint, ela pausa naquele ponto."
                            ]
                        )

                        helpSection(
                            title: "7. Ler o estado da CPU",
                            lines: [
                                "ACC mostra o acumulador.",
                                "PC mostra o endereço da próxima instrução.",
                                "RI mostra a instrução atual lida.",
                                "REM e RDM ajudam a acompanhar acesso de memória.",
                                "Flag N indica valor negativo e Flag Z indica zero."
                            ]
                        )

                        helpSection(
                            title: "8. Dica de uso",
                            lines: [
                                "Selecione um endereço da memória, altere o valor e use 1-Step para observar o comportamento da máquina passo a passo.",
                                "Isso é o melhor jeito de estudar como o NEANDER funciona."
                            ]
                        )
                    }
                    .padding(20)
                }
                .navigationTitle("Como usar o app")
                .background(Color.clear)
            }
            .frame(minWidth: 560, minHeight: 560)
            .background(Color(NSColor.windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .shadow(radius: 18)
            .scaleEffect(animateCard ? 1 : 0.96)
            .opacity(animateCard ? 1 : 0)
            .animation(.easeOut(duration: 0.22), value: animateCard)
            .padding(22)
            .onAppear {
                animateCard = true
            }
            .overlay(alignment: .topLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(.red)
                        .padding(8)
                        .background(Color.white.opacity(0.92))
                        .clipShape(Circle())
                        .shadow(radius: 2)
                }
                .buttonStyle(.plain)
                .padding(.top, 12)
                .padding(.leading, 12)
                .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func helpSection(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text("•")
                    Text(line)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(14)
        .background(Color.gray.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

#Preview {
    ContentView()
}
