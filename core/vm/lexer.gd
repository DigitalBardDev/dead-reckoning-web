extends RefCounted

const MAX_SOURCE_BYTES: int = 16384
const MAX_TOKENS: int = 8192

enum TokenType {
	EOF,
	NUMBER,
	STRING,
	IDENT,
	# Keywords
	KW_LET,
	KW_FN,
	KW_IF,
	KW_ELIF,
	KW_ELSE,
	KW_WHILE,
	KW_RETURN,
	KW_TRUE,
	KW_FALSE,
	KW_AND,
	KW_OR,
	KW_NOT,
	# Punctuation
	LPAREN,
	RPAREN,
	LBRACE,
	RBRACE,
	COMMA,
	SEMICOLON,
	# Operators
	PLUS,
	MINUS,
	STAR,
	SLASH,
	PERCENT,
	ASSIGN,
	EQ,
	NEQ,
	LT,
	LTE,
	GT,
	GTE,
}

const KEYWORDS: Dictionary = {
	"let": TokenType.KW_LET,
	"fn": TokenType.KW_FN,
	"if": TokenType.KW_IF,
	"elif": TokenType.KW_ELIF,
	"else": TokenType.KW_ELSE,
	"while": TokenType.KW_WHILE,
	"return": TokenType.KW_RETURN,
	"true": TokenType.KW_TRUE,
	"false": TokenType.KW_FALSE,
	"and": TokenType.KW_AND,
	"or": TokenType.KW_OR,
	"not": TokenType.KW_NOT,
}


static func tokenize(source: String) -> Dictionary:
	var errors: Array[Dictionary] = []
	var tokens: Array[Dictionary] = []

	var byte_size: int = source.to_utf8_buffer().size()
	if byte_size > MAX_SOURCE_BYTES:
		errors.append({
			"line": 1,
			"message": "Source exceeds maximum size of %d bytes (got %d bytes)." % [MAX_SOURCE_BYTES, byte_size],
		})
		return {"ok": false, "tokens": tokens, "errors": errors}

	var length: int = source.length()
	var i: int = 0
	var line: int = 1

	while i < length:
		var ch: String = source[i]

		# Whitespace
		if ch == " " or ch == "\t" or ch == "\r":
			i += 1
			continue
		if ch == "\n":
			line += 1
			i += 1
			continue

		# Line comments
		if ch == "#":
			while i < length and source[i] != "\n":
				i += 1
			continue

		if tokens.size() >= MAX_TOKENS:
			errors.append({
				"line": line,
				"message": "Token count exceeds maximum limit of %d." % MAX_TOKENS,
			})
			return {"ok": false, "tokens": tokens, "errors": errors}

		# String literal (allowed only as label argument to debug())
		if ch == "\"":
			var start_line: int = line
			i += 1
			var value: String = ""
			var closed: bool = false
			var reported_unterminated: bool = false
			while i < length:
				var sc: String = source[i]
				if sc == "\"":
					i += 1
					closed = true
					break
				if sc == "\n":
					errors.append({
						"line": start_line,
						"message": "Unterminated string literal.",
					})
					reported_unterminated = true
					break
				if sc == "\\":
					i += 1
					if i >= length:
						errors.append({
							"line": start_line,
							"message": "Unterminated escape sequence in string literal.",
						})
						reported_unterminated = true
						break
					var esc: String = source[i]
					match esc:
						"\"":
							value += "\""
						"\\":
							value += "\\"
						"n":
							value += "\n"
						"t":
							value += "\t"
						_:
							errors.append({
								"line": start_line,
								"message": "Invalid escape sequence '\\%s' in string literal." % esc,
							})
							value += esc
					i += 1
				else:
					value += sc
					i += 1
			if not closed and not reported_unterminated:
				errors.append({
					"line": start_line,
					"message": "Unterminated string literal.",
				})
			if closed:
				tokens.append({"type": TokenType.STRING, "value": value, "line": start_line})
			continue

		# Number literal (float / int / scientific notation)
		if _is_digit(ch):
			var start_idx: int = i
			var bad_num: bool = false

			while i < length and _is_digit(source[i]):
				i += 1

			if i < length and source[i] == ".":
				i += 1
				if i >= length or not _is_digit(source[i]):
					bad_num = true
				else:
					while i < length and _is_digit(source[i]):
						i += 1

			if not bad_num and i < length and (source[i] == "e" or source[i] == "E"):
				i += 1
				if i < length and (source[i] == "+" or source[i] == "-"):
					i += 1
				if i >= length or not _is_digit(source[i]):
					bad_num = true
				else:
					while i < length and _is_digit(source[i]):
						i += 1

			# Reject trailing decimal point or identifier characters glued to number (e.g. 1.2.3 or 12abc)
			if not bad_num and i < length and (source[i] == "." or _is_ident_start(source[i])):
				bad_num = true
				while i < length and (source[i] == "." or _is_ident_part(source[i])):
					i += 1

			var raw_num: String = source.substr(start_idx, i - start_idx)
			if bad_num:
				errors.append({
					"line": line,
					"message": "Malformed numeric literal '%s'." % raw_num,
				})
				continue

			var parsed_val: float = raw_num.to_float()
			if is_nan(parsed_val) or is_inf(parsed_val):
				errors.append({
					"line": line,
					"message": "Numeric literal '%s' overflows finite float range." % raw_num,
				})
				continue

			tokens.append({"type": TokenType.NUMBER, "value": parsed_val, "line": line})
			continue

		# Identifiers and keywords
		if _is_ident_start(ch):
			var start_ident: int = i
			i += 1
			while i < length and _is_ident_part(source[i]):
				i += 1
			var ident: String = source.substr(start_ident, i - start_ident)
			if KEYWORDS.has(ident):
				tokens.append({"type": KEYWORDS[ident], "value": ident, "line": line})
			else:
				tokens.append({"type": TokenType.IDENT, "value": ident, "line": line})
			continue

		# Two-character operators
		var next_ch: String = source[i + 1] if (i + 1) < length else ""
		if ch == "=" and next_ch == "=":
			tokens.append({"type": TokenType.EQ, "value": "==", "line": line})
			i += 2
			continue
		if ch == "!" and next_ch == "=":
			tokens.append({"type": TokenType.NEQ, "value": "!=", "line": line})
			i += 2
			continue
		if ch == "<" and next_ch == "=":
			tokens.append({"type": TokenType.LTE, "value": "<=", "line": line})
			i += 2
			continue
		if ch == ">" and next_ch == "=":
			tokens.append({"type": TokenType.GTE, "value": ">=", "line": line})
			i += 2
			continue

		# Single-character tokens
		match ch:
			"(":
				tokens.append({"type": TokenType.LPAREN, "value": "(", "line": line})
				i += 1
			")":
				tokens.append({"type": TokenType.RPAREN, "value": ")", "line": line})
				i += 1
			"{":
				tokens.append({"type": TokenType.LBRACE, "value": "{", "line": line})
				i += 1
			"}":
				tokens.append({"type": TokenType.RBRACE, "value": "}", "line": line})
				i += 1
			",":
				tokens.append({"type": TokenType.COMMA, "value": ",", "line": line})
				i += 1
			";":
				tokens.append({"type": TokenType.SEMICOLON, "value": ";", "line": line})
				i += 1
			"+":
				tokens.append({"type": TokenType.PLUS, "value": "+", "line": line})
				i += 1
			"-":
				tokens.append({"type": TokenType.MINUS, "value": "-", "line": line})
				i += 1
			"*":
				tokens.append({"type": TokenType.STAR, "value": "*", "line": line})
				i += 1
			"/":
				tokens.append({"type": TokenType.SLASH, "value": "/", "line": line})
				i += 1
			"%":
				tokens.append({"type": TokenType.PERCENT, "value": "%", "line": line})
				i += 1
			"=":
				tokens.append({"type": TokenType.ASSIGN, "value": "=", "line": line})
				i += 1
			"<":
				tokens.append({"type": TokenType.LT, "value": "<", "line": line})
				i += 1
			">":
				tokens.append({"type": TokenType.GT, "value": ">", "line": line})
				i += 1
			_:
				errors.append({
					"line": line,
					"message": "Unexpected character '%s'." % ch,
				})
				i += 1

	tokens.append({"type": TokenType.EOF, "value": "", "line": line})
	return {
		"ok": errors.is_empty(),
		"tokens": tokens,
		"errors": errors,
	}


static func _is_digit(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return code >= 48 and code <= 57


static func _is_ident_start(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code == 95


static func _is_ident_part(ch: String) -> bool:
	return _is_ident_start(ch) or _is_digit(ch)
