extends RefCounted

const Lexer = preload("res://core/vm/lexer.gd")
const TT = Lexer.TokenType

const MAX_AST_DEPTH: int = 32
const MAX_ERRORS: int = 32

var _tokens: Array[Dictionary] = []
var _pos: int = 0
var _errors: Array[Dictionary] = []
var _depth: int = 0
var _depth_exceeded: bool = false


static func parse(tokens: Array[Dictionary]) -> Dictionary:
	var parser := new()
	return parser._parse_program(tokens)


func _parse_program(tokens: Array[Dictionary]) -> Dictionary:
	_tokens = tokens
	_pos = 0
	_errors = []
	_depth = 0
	_depth_exceeded = false

	var globals: Array[Dictionary] = []
	var functions: Array[Dictionary] = []

	while not _is_at_end() and not _depth_exceeded and _errors.size() < MAX_ERRORS:
		while _match(TT.SEMICOLON):
			pass
		if _is_at_end():
			break

		var tok: Dictionary = _peek()
		if tok["type"] == TT.KW_LET:
			var decl: Dictionary = _parse_let_stmt()
			if not decl.is_empty():
				globals.append(decl)
		elif tok["type"] == TT.KW_FN:
			var fn_decl: Dictionary = _parse_fn_decl()
			if not fn_decl.is_empty():
				functions.append(fn_decl)
		else:
			_add_error(
				tok["line"],
				"Expected top-level 'let' or 'fn' declaration, got '%s'." % str(tok["value"])
			)
			_synchronize_top_level()

	var program_node: Dictionary = {
		"kind": "program",
		"globals": globals,
		"functions": functions,
		"line": 1,
		"depth": 0,
	}
	return {
		"ok": _errors.is_empty(),
		"ast": program_node,
		"errors": _errors,
	}


func _enter_depth(line: int) -> bool:
	_depth += 1
	if _depth > MAX_AST_DEPTH:
		if not _depth_exceeded:
			_depth_exceeded = true
			_add_error(line, "AST nesting depth exceeds maximum limit of %d." % MAX_AST_DEPTH)
		return false
	return true


func _exit_depth() -> void:
	_depth -= 1


func _parse_fn_decl() -> Dictionary:
	var fn_tok: Dictionary = _advance()
	if not _enter_depth(fn_tok["line"]):
		return {}

	var name_tok: Dictionary = _expect(TT.IDENT, "Expected function name after 'fn'.")
	if name_tok.is_empty():
		_exit_depth()
		_synchronize_top_level()
		return {}

	if _expect(TT.LPAREN, "Expected '(' after function name '%s'." % str(name_tok["value"])).is_empty():
		_exit_depth()
		_synchronize_top_level()
		return {}

	var params: Array[String] = []
	if not _check(TT.RPAREN):
		while true:
			var param_tok: Dictionary = _expect(TT.IDENT, "Expected parameter name.")
			if param_tok.is_empty():
				_exit_depth()
				_synchronize_top_level()
				return {}
			params.append(str(param_tok["value"]))
			if not _match(TT.COMMA):
				break

	if _expect(TT.RPAREN, "Expected ')' after function parameters.").is_empty():
		_exit_depth()
		_synchronize_top_level()
		return {}

	var body: Dictionary = _parse_block()
	_exit_depth()
	if body.is_empty():
		return {}

	return {
		"kind": "fn_decl",
		"name": str(name_tok["value"]),
		"params": params,
		"body": body,
		"line": fn_tok["line"],
	}


func _parse_block() -> Dictionary:
	var open_tok: Dictionary = _expect(TT.LBRACE, "Expected '{' to start block.")
	if open_tok.is_empty():
		return {}
	if not _enter_depth(open_tok["line"]):
		return {}

	var stmts: Array[Dictionary] = []
	while not _is_at_end() and not _check(TT.RBRACE) and not _depth_exceeded and _errors.size() < MAX_ERRORS:
		while _match(TT.SEMICOLON):
			pass
		if _check(TT.RBRACE) or _is_at_end():
			break
		var stmt: Dictionary = _parse_stmt()
		if not stmt.is_empty():
			stmts.append(stmt)
		while _match(TT.SEMICOLON):
			pass

	if not _depth_exceeded:
		_expect(TT.RBRACE, "Expected '}' to close block.")
	_exit_depth()
	return {
		"kind": "block",
		"stmts": stmts,
		"line": open_tok["line"],
	}


func _parse_stmt() -> Dictionary:
	var tok: Dictionary = _peek()
	match tok["type"]:
		TT.KW_LET:
			return _parse_let_stmt()
		TT.KW_IF:
			return _parse_if_stmt()
		TT.KW_WHILE:
			return _parse_while_stmt()
		TT.KW_RETURN:
			return _parse_return_stmt()
		TT.IDENT:
			if _peek_next()["type"] == TT.ASSIGN:
				return _parse_assign_stmt()
			return _parse_expr_stmt()
		_:
			return _parse_expr_stmt()


func _parse_let_stmt() -> Dictionary:
	var let_tok: Dictionary = _advance()
	if not _enter_depth(let_tok["line"]):
		return {}

	var name_tok: Dictionary = _expect(TT.IDENT, "Expected variable name after 'let'.")
	if name_tok.is_empty():
		_exit_depth()
		_synchronize_stmt()
		return {}

	if _expect(TT.ASSIGN, "Expected '=' after variable name '%s'." % str(name_tok["value"])).is_empty():
		_exit_depth()
		_synchronize_stmt()
		return {}

	var value_expr: Dictionary = _parse_expr()
	_exit_depth()
	if value_expr.is_empty():
		return {}

	return {
		"kind": "let_stmt",
		"name": str(name_tok["value"]),
		"value": value_expr,
		"line": let_tok["line"],
	}


func _parse_assign_stmt() -> Dictionary:
	var name_tok: Dictionary = _advance()
	var _eq_tok: Dictionary = _advance()
	if not _enter_depth(name_tok["line"]):
		return {}

	var value_expr: Dictionary = _parse_expr()
	_exit_depth()
	if value_expr.is_empty():
		return {}

	return {
		"kind": "assign_stmt",
		"name": str(name_tok["value"]),
		"value": value_expr,
		"line": name_tok["line"],
	}


func _parse_if_stmt() -> Dictionary:
	var if_tok: Dictionary = _advance()
	if not _enter_depth(if_tok["line"]):
		return {}

	var branches: Array[Dictionary] = []
	var cond: Dictionary = _parse_expr()
	var body: Dictionary = _parse_block()
	if not cond.is_empty() and not body.is_empty():
		branches.append({"cond": cond, "body": body, "line": if_tok["line"]})

	while _check(TT.KW_ELIF) and not _depth_exceeded and _errors.size() < MAX_ERRORS:
		var elif_tok: Dictionary = _advance()
		var elif_cond: Dictionary = _parse_expr()
		var elif_body: Dictionary = _parse_block()
		if not elif_cond.is_empty() and not elif_body.is_empty():
			branches.append({"cond": elif_cond, "body": elif_body, "line": elif_tok["line"]})

	var else_body: Dictionary = {}
	if _match(TT.KW_ELSE) and not _depth_exceeded:
		else_body = _parse_block()

	_exit_depth()
	return {
		"kind": "if_stmt",
		"branches": branches,
		"else_body": else_body,
		"line": if_tok["line"],
	}


func _parse_while_stmt() -> Dictionary:
	var while_tok: Dictionary = _advance()
	if not _enter_depth(while_tok["line"]):
		return {}

	var cond: Dictionary = _parse_expr()
	var body: Dictionary = _parse_block()
	_exit_depth()
	if cond.is_empty() or body.is_empty():
		return {}

	return {
		"kind": "while_stmt",
		"cond": cond,
		"body": body,
		"line": while_tok["line"],
	}


func _parse_return_stmt() -> Dictionary:
	var ret_tok: Dictionary = _advance()
	if not _enter_depth(ret_tok["line"]):
		return {}

	var value_expr: Dictionary = {}
	var next_tok: Dictionary = _peek()
	if (
		not _is_at_end()
		and next_tok["type"] != TT.RBRACE
		and next_tok["type"] != TT.SEMICOLON
		and next_tok["line"] == ret_tok["line"]
	):
		value_expr = _parse_expr()

	_exit_depth()
	return {
		"kind": "return_stmt",
		"value": value_expr,
		"line": ret_tok["line"],
	}


func _parse_expr_stmt() -> Dictionary:
	var line: int = _peek()["line"]
	var expr: Dictionary = _parse_expr()
	if expr.is_empty():
		_synchronize_stmt()
		return {}
	return {
		"kind": "expr_stmt",
		"expr": expr,
		"line": line,
	}


func _parse_expr() -> Dictionary:
	return _parse_or()


func _parse_or() -> Dictionary:
	var left: Dictionary = _parse_and()
	if left.is_empty():
		return {}

	var chain_depth: int = 0
	while _check(TT.KW_OR) and not _depth_exceeded:
		var op_tok: Dictionary = _advance()
		chain_depth += 1
		if _depth + chain_depth > MAX_AST_DEPTH:
			_depth_exceeded = true
			_add_error(op_tok["line"], "AST nesting depth exceeds maximum limit of %d." % MAX_AST_DEPTH)
			return {}
		var right: Dictionary = _parse_and()
		if right.is_empty():
			return {}
		left = {
			"kind": "binary",
			"op": "or",
			"left": left,
			"right": right,
			"line": op_tok["line"],
		}
	return left


func _parse_and() -> Dictionary:
	var left: Dictionary = _parse_not()
	if left.is_empty():
		return {}

	var chain_depth: int = 0
	while _check(TT.KW_AND) and not _depth_exceeded:
		var op_tok: Dictionary = _advance()
		chain_depth += 1
		if _depth + chain_depth > MAX_AST_DEPTH:
			_depth_exceeded = true
			_add_error(op_tok["line"], "AST nesting depth exceeds maximum limit of %d." % MAX_AST_DEPTH)
			return {}
		var right: Dictionary = _parse_not()
		if right.is_empty():
			return {}
		left = {
			"kind": "binary",
			"op": "and",
			"left": left,
			"right": right,
			"line": op_tok["line"],
		}
	return left


func _parse_not() -> Dictionary:
	if _check(TT.KW_NOT):
		var op_tok: Dictionary = _advance()
		if not _enter_depth(op_tok["line"]):
			return {}
		var operand: Dictionary = _parse_not()
		_exit_depth()
		if operand.is_empty():
			return {}
		return {
			"kind": "unary",
			"op": "not",
			"operand": operand,
			"line": op_tok["line"],
		}
	return _parse_comparison()


func _parse_comparison() -> Dictionary:
	var left: Dictionary = _parse_additive()
	if left.is_empty():
		return {}

	if _check(TT.EQ) or _check(TT.NEQ) or _check(TT.LT) or _check(TT.LTE) or _check(TT.GT) or _check(TT.GTE):
		var op_tok: Dictionary = _advance()
		if not _enter_depth(op_tok["line"]):
			return {}
		var right: Dictionary = _parse_additive()
		_exit_depth()
		if right.is_empty():
			return {}
		return {
			"kind": "binary",
			"op": str(op_tok["value"]),
			"left": left,
			"right": right,
			"line": op_tok["line"],
		}
	return left


func _parse_additive() -> Dictionary:
	var left: Dictionary = _parse_multiplicative()
	if left.is_empty():
		return {}

	var chain_depth: int = 0
	while not _depth_exceeded:
		# Do not treat a '-' on a new line as binary subtraction when it begins a new statement.
		if _check(TT.MINUS) and _peek()["line"] != _previous()["line"]:
			break
		if not (_check(TT.PLUS) or _check(TT.MINUS)):
			break
		var op_tok: Dictionary = _advance()
		chain_depth += 1
		if _depth + chain_depth > MAX_AST_DEPTH:
			_depth_exceeded = true
			_add_error(op_tok["line"], "AST nesting depth exceeds maximum limit of %d." % MAX_AST_DEPTH)
			return {}
		var right: Dictionary = _parse_multiplicative()
		if right.is_empty():
			return {}
		left = {
			"kind": "binary",
			"op": str(op_tok["value"]),
			"left": left,
			"right": right,
			"line": op_tok["line"],
		}
	return left


func _parse_multiplicative() -> Dictionary:
	var left: Dictionary = _parse_unary()
	if left.is_empty():
		return {}

	var chain_depth: int = 0
	while (_check(TT.STAR) or _check(TT.SLASH) or _check(TT.PERCENT)) and not _depth_exceeded:
		var op_tok: Dictionary = _advance()
		chain_depth += 1
		if _depth + chain_depth > MAX_AST_DEPTH:
			_depth_exceeded = true
			_add_error(op_tok["line"], "AST nesting depth exceeds maximum limit of %d." % MAX_AST_DEPTH)
			return {}
		var right: Dictionary = _parse_unary()
		if right.is_empty():
			return {}
		left = {
			"kind": "binary",
			"op": str(op_tok["value"]),
			"left": left,
			"right": right,
			"line": op_tok["line"],
		}
	return left


func _parse_unary() -> Dictionary:
	if _check(TT.MINUS):
		var op_tok: Dictionary = _advance()
		if not _enter_depth(op_tok["line"]):
			return {}
		var operand: Dictionary = _parse_unary()
		_exit_depth()
		if operand.is_empty():
			return {}
		return {
			"kind": "unary",
			"op": "-",
			"operand": operand,
			"line": op_tok["line"],
		}
	return _parse_primary()


func _parse_primary() -> Dictionary:
	var tok: Dictionary = _peek()
	match tok["type"]:
		TT.NUMBER:
			_advance()
			return {"kind": "literal_float", "value": float(tok["value"]), "line": tok["line"]}
		TT.KW_TRUE:
			_advance()
			return {"kind": "literal_bool", "value": true, "line": tok["line"]}
		TT.KW_FALSE:
			_advance()
			return {"kind": "literal_bool", "value": false, "line": tok["line"]}
		TT.STRING:
			_advance()
			return {"kind": "literal_string", "value": str(tok["value"]), "line": tok["line"]}
		TT.IDENT:
			_advance()
			if _check(TT.LPAREN) and _peek()["line"] == tok["line"]:
				return _parse_call(tok)
			return {"kind": "ident", "name": str(tok["value"]), "line": tok["line"]}
		TT.LPAREN:
			_advance()
			if not _enter_depth(tok["line"]):
				return {}
			var inner: Dictionary = _parse_expr()
			if not _depth_exceeded:
				_expect(TT.RPAREN, "Expected ')' after expression.")
			_exit_depth()
			return inner
		_:
			_add_error(tok["line"], "Unexpected token '%s' in expression." % str(tok["value"]))
			return {}


func _parse_call(name_tok: Dictionary) -> Dictionary:
	_advance() # consume '('
	if not _enter_depth(name_tok["line"]):
		return {}

	var args: Array[Dictionary] = []
	if not _check(TT.RPAREN):
		while not _is_at_end() and not _depth_exceeded and _errors.size() < MAX_ERRORS:
			var arg: Dictionary = _parse_expr()
			if arg.is_empty():
				break
			args.append(arg)
			if not _match(TT.COMMA):
				break

	if not _depth_exceeded:
		_expect(TT.RPAREN, "Expected ')' after arguments to '%s'." % str(name_tok["value"]))
	_exit_depth()
	return {
		"kind": "call",
		"callee": str(name_tok["value"]),
		"args": args,
		"line": name_tok["line"],
	}


func _peek() -> Dictionary:
	return _tokens[_pos]


func _peek_next() -> Dictionary:
	if _pos + 1 < _tokens.size():
		return _tokens[_pos + 1]
	return _tokens[_tokens.size() - 1]


func _previous() -> Dictionary:
	if _pos > 0:
		return _tokens[_pos - 1]
	return _tokens[0]


func _is_at_end() -> bool:
	return _peek()["type"] == TT.EOF


func _check(token_type: int) -> bool:
	return _peek()["type"] == token_type


func _advance() -> Dictionary:
	if not _is_at_end():
		_pos += 1
	return _tokens[_pos - 1]


func _match(token_type: int) -> bool:
	if _check(token_type):
		_advance()
		return true
	return false


func _expect(token_type: int, message: String) -> Dictionary:
	if _check(token_type):
		return _advance()
	_add_error(_peek()["line"], message)
	return {}


func _add_error(line: int, message: String) -> void:
	if _errors.size() < MAX_ERRORS:
		_errors.append({"line": line, "message": message})


func _synchronize_top_level() -> void:
	if not _is_at_end():
		_advance()
	while not _is_at_end():
		var t: int = _peek()["type"]
		if t == TT.KW_LET or t == TT.KW_FN:
			return
		_advance()


func _synchronize_stmt() -> void:
	var err_line: int = _peek()["line"]
	while not _is_at_end():
		var t: int = _peek()["type"]
		if t == TT.RBRACE or t == TT.SEMICOLON:
			return
		if _peek()["line"] > err_line:
			return
		_advance()
