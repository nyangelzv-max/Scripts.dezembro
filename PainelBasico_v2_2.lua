--[[
	PAINEL BÁSICO 2.2  |  LocalScript
	Onde colocar: StarterPlayer > StarterPlayerScripts

	Painel arrastável, criado 100% por código:
	  1) Personagem -> velocidade e pulo do Humanoid (JumpPower ou JumpHeight)
	  2) Câmera     -> campo de visão (FOV)
	  3) NPCs       -> destaque azul (Highlight), contagem e lista dos mais próximos
	  4) Detecção   -> raycast do centro da tela (ou do mouse): NPC, jogador ou objeto mirado
	  5) Extras     -> predefinições, restaurar padrões e medidor de FPS/ping

	NOVIDADES DA 2.2
	  - NPCs: varredura em lotes (sem engasgo), busca por tag ou por pastas, filtros por
	    nome/tag/atributo, raio máximo de destaque e lista dos NPCs mais próximos
	  - Predefinições de velocidade/pulo/FOV (editáveis no CONFIG)
	  - Atributos do Humanoid/câmera orientados a dados (CONFIG.STATS)
	  - Detecção pausa com o menu do Roblox aberto; opções IgnoreWater e RespectCanCollide
	  - Rótulos do MicroProfiler (PainelBasico.*) para medir o custo de cada tarefa
	  - CONFIG validado e congelado antes de qualquer módulo rodar

	OBSERVAÇÃO: com StreamingEnabled, só aparecem NPCs que já foram carregados no seu cliente.

	LIMITAÇÃO (cliente x servidor):
	Este é um LocalScript. Velocidade, pulo e FOV mudam só no SEU cliente: o servidor não
	enxerga esses valores e o próprio jogo (ou um anti-cheat) pode revertê-los. Num jogo
	multiplayer seu, valores que precisam valer para todos devem ser validados e aplicados
	por um Script no servidor (por exemplo, recebendo o pedido via RemoteEvent). Isso NÃO
	foi implementado de propósito: o painel é uma ferramenta local de teste e depuração.
]]

--------------------------------------------------------------------
-- 1. SERVIÇOS
--------------------------------------------------------------------
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local StatsService = game:GetService("Stats")
local GuiService = game:GetService("GuiService")

--------------------------------------------------------------------
-- 2. CONFIGURAÇÕES (tudo que é personalizável fica aqui)
--------------------------------------------------------------------
local CONFIG = {
	VERSION = "2.2",
	GUI_NAME = "PainelBasico",
	DISPLAY_ORDER = 100, -- prioridade da GUI sobre as demais

	-- Estado inicial do painel
	DEFAULTS = {
		npcEnabled = false,
		detectionEnabled = true,
		collapsed = false,
		aimMouse = false, -- true = o raycast usa a posição do mouse em vez do centro da tela
		perfEnabled = false, -- true = começa mostrando FPS e ping
	},

	-- Atributos ajustados pelos botões [-] e [+]
	--   target: "humanoid" ou "camera" | property: propriedade real do Roblox
	--   min/max: limites | step: quanto muda por clique | decimals: casas exibidas
	STATS = {
		walkSpeed = { label = "Velocidade", target = "humanoid", property = "WalkSpeed", min = 4, max = 100, step = 4, decimals = 0 },
		jumpPower = { label = "Pulo (força)", target = "humanoid", property = "JumpPower", min = 10, max = 200, step = 10, decimals = 0 },
		jumpHeight = { label = "Pulo (altura)", target = "humanoid", property = "JumpHeight", min = 1, max = 50, step = 1, decimals = 1 },
		fieldOfView = { label = "Campo de visão", target = "camera", property = "FieldOfView", min = 30, max = 120, step = 5, decimals = 0 },
	},

	-- Destaque de NPCs
	NPC = {
		FILL_COLOR = Color3.fromRGB(0, 140, 255), -- azul
		FILL_TRANSPARENCY = 0.5,
		OUTLINE_COLOR = Color3.fromRGB(255, 255, 255),
		OUTLINE_TRANSPARENCY = 0,
		DEPTH_MODE = Enum.HighlightDepthMode.AlwaysOnTop, -- Occluded = não aparece através de paredes
		MAX_HIGHLIGHTS = 31, -- limite do Roblox: só ~31 Highlights são desenhados ao mesmo tempo
		RANK_INTERVAL = 1, -- segundos entre reordenações (roda se houver NPCs demais ou MAX_DISTANCE finito)
		MAX_DISTANCE = math.huge, -- só destaca NPCs até essa distância (studs); math.huge = sem limite
		HIGHLIGHT_NAME = "PainelBasico_NpcHighlight",
		HIGHLIGHT_TAG = "PainelBasico_NpcHighlight", -- usada para limpar sobras de execuções anteriores

		-- Como encontrar os NPCs (padrão: todo Humanoid fora de personagens de jogadores)
		NPC_TAG = "", -- se o jogo marca os NPCs (CollectionService), coloque a tag aqui: bem mais leve
		ROOTS = {}, -- nomes de pastas em Workspace onde procurar (ex.: { "NPCs" }); vazio = Workspace inteiro
		SCAN_BATCH = 2000, -- instâncias examinadas por frame na varredura inicial

		-- Filtros (avaliados quando o NPC é encontrado)
		EXCLUDE_NAMES = {}, -- nomes exatos de modelos a ignorar
		EXCLUDE_TAGS = {}, -- tags que fazem o modelo ser ignorado
		EXCLUDE_ATTRIBUTE = "", -- atributo (verdadeiro) que faz o modelo ser ignorado

		-- Lista dos NPCs mais próximos
		LIST_SIZE = 5, -- linhas da lista (0 = esconde)
		LIST_INTERVAL = 0.5, -- segundos entre atualizações
	},

	-- Detecção de objetos
	DETECTION = {
		INTERVAL = 0.1, -- segundos entre cada raycast
		DISTANCE = 100, -- alcance do raio, em studs
		IGNORE_WATER = false, -- true = o raio atravessa a água do terreno
		RESPECT_CAN_COLLIDE = false, -- true = ignora partes com CanCollide desligado
	},

	-- Medidor de desempenho
	PERF = {
		INTERVAL = 0.5, -- segundos entre cada atualização de FPS/ping
	},

	-- Quais ids de STATS são a "força" e a "altura" do pulo (vale o que o Humanoid usa)
	JUMP = { POWER = "jumpPower", HEIGHT = "jumpHeight" },

	-- Predefinições (no máximo 4). Use ids de STATS; os valores são limitados por min/max.
	-- Do pulo, só vale o que o Humanoid está usando (UseJumpPower).
	PRESETS = {
		{ label = "Rápido", walkSpeed = 32, jumpPower = 80, jumpHeight = 10 },
		{ label = "Pulo alto", jumpPower = 140, jumpHeight = 25 },
		{ label = "Visão ampla", fieldOfView = 100 },
	},

	-- Aparência (tema escuro)
	THEME = {
		PANEL = Color3.fromRGB(18, 20, 26),
		SURFACE = Color3.fromRGB(30, 33, 43),
		STROKE = Color3.fromRGB(50, 55, 69),
		TEXT = Color3.fromRGB(232, 234, 240),
		MUTED = Color3.fromRGB(139, 147, 167),
		DISABLED = Color3.fromRGB(88, 94, 110),
		ACCENT = Color3.fromRGB(59, 156, 255),
		SWITCH_OFF = Color3.fromRGB(62, 67, 82),
		KNOB = Color3.fromRGB(255, 255, 255),
		FONT = Enum.Font.Gotham,
		FONT_MEDIUM = Enum.Font.GothamMedium,
		FONT_BOLD = Enum.Font.GothamBold,
	},

	-- Medidas (celular usa alvos de toque maiores)
	LAYOUT = {
		MARGIN = 10, -- distância mínima das bordas da tela
		PADDING = 10, -- espaço interno do painel
		GAP = 6, -- espaço entre elementos
		MIN_BODY_HEIGHT = 80,
		CARD_HEIGHT = 54,
		VALUE_WIDTH = 52,
		SECTION_HEIGHT = 16,
		STATUS_HEIGHT = 16,
		SWITCH_WIDTH = 40,
		SWITCH_HEIGHT = 22,
		KNOB_SIZE = 16,
		KNOB_OFFSET = 3,
		REPEAT_DELAY = 0.4, -- segurar [-]/[+] por tanto tempo começa a repetir
		REPEAT_INTERVAL = 0.08, -- intervalo entre repetições
		REPEAT_SUPPRESS = 0.3, -- ignora o clique que o Roblox dispara ao soltar depois de repetir
		PANEL_WIDTH = { DESKTOP = 264, TOUCH = 284 },
		ROW_HEIGHT = { DESKTOP = 32, TOUCH = 40 },
		HEADER_HEIGHT = { DESKTOP = 34, TOUCH = 42 },
		TEXT_SIZE = { DESKTOP = 13, TOUCH = 15 },
	},

	-- Textos exibidos (centralizados para facilitar tradução)
	TEXT = {
		TITLE = "Painel Básico",
		SECTION_CHARACTER = "PERSONAGEM",
		SECTION_CAMERA = "CÂMERA",
		SECTION_NPC = "NPCS",
		SECTION_DETECTION = "DETECÇÃO",
		NPC_SWITCH = "Destacar NPCs",
		DETECTION_SWITCH = "Detecção de objetos",
		NO_VALUE = "--",
		NPC_OFF = "Desligado",
		NPC_STATUS = "%.0f NPCs · %.0f destacados",
		DETECTION_OFF = "Detecção desligada",
		NO_CAMERA = "Sem câmera disponível",
		NOTHING = "Nada à frente",
		KIND_NPC = "NPC",
		KIND_PLAYER = "Jogador",
		KIND_TERRAIN = "Terreno",
		KIND_OBJECT = "Objeto",
		HEALTH = "Vida %.0f/%.0f",
		DISTANCE = "%.0f studs",
		HEALTH_INFINITE = "Vida infinita",
		HEALTH_UNKNOWN = "Vida --",
		RESTORE = "Restaurar padrões",
		AIM_SWITCH = "Mira pelo mouse",
		SECTION_PERF = "DESEMPENHO",
		PERF_SWITCH = "Mostrar FPS e ping",
		PERF_OFF = "Desligado",
		PERF_STATUS = "FPS %s · Ping %s",
		PING_VALUE = "%.0f ms",
		NPC_SCANNING = "Procurando NPCs...",
		SECTION_PRESETS = "PREDEFINIÇÕES",
	},
}

--------------------------------------------------------------------
-- 3. UTILIDADES
--------------------------------------------------------------------
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Guarda conexões, instâncias e funções para limpar tudo de uma vez
local function createMaid()
	local items = {}
	local maid = {}

	function maid.give(item)
		items[#items + 1] = item
		return item
	end

	function maid.clean()
		local pending = items
		items = {}
		for _, item in ipairs(pending) do
			local kind = typeof(item)
			if kind == "RBXScriptConnection" then
				item:Disconnect()
			elseif kind == "Instance" then
				item:Destroy()
			elseif kind == "function" then
				item()
			end
		end
	end

	return maid
end

-- Tarefa periódica leve: UMA conexão Heartbeat com limitador de frequência.
-- Se a tarefa der erro, avisa uma vez e para (evita spam no Output).
local function createTicker(interval, callback, runImmediately, label)
	local ticker = {}
	local connection = nil
	local elapsed = 0

	function ticker.start()
		if connection then
			return
		end
		elapsed = runImmediately and interval or 0
		connection = RunService.Heartbeat:Connect(function(deltaTime)
			elapsed = elapsed + deltaTime
			if elapsed < interval then
				return
			end
			elapsed = 0
			if label then
				debug.profilebegin(label) -- aparece no MicroProfiler
			end
			local ok, err = pcall(callback)
			if label then
				debug.profileend()
			end
			if not ok then
				warn("[PainelBasico] erro em tarefa periódica: " .. tostring(err))
				ticker.stop()
			end
		end)
	end

	function ticker.stop()
		if connection then
			connection:Disconnect()
			connection = nil
		end
	end

	function ticker.isRunning()
		return connection ~= nil
	end

	return ticker
end

-- Cria uma instância com propriedades e pai (o pai vai por último: é mais rápido)
local function create(className, properties, parent)
	local instance = Instance.new(className)
	for property, value in pairs(properties) do
		instance[property] = value
	end
	instance.Parent = parent
	return instance
end

local function merge(base, extra)
	local result = {}
	for key, value in pairs(base) do
		result[key] = value
	end
	for key, value in pairs(extra) do
		result[key] = value
	end
	return result
end

local function round(value, decimals)
	local factor = 10 ^ decimals
	return math.floor(value * factor + 0.5) / factor
end

local function formatNumber(value, decimals)
	return string.format("%." .. decimals .. "f", value)
end

-- Só mexe na GUI se o texto realmente mudou
local function setText(label, text)
	if label.Text ~= text then
		label.Text = text
	end
end

-- Texto de vida que aguenta valores estranhos (MaxHealth 0, infinito, NaN)
local function formatHealth(humanoid)
	local TEXT = CONFIG.TEXT
	local health, maxHealth = humanoid.Health, humanoid.MaxHealth
	if health ~= health or maxHealth ~= maxHealth then
		return TEXT.HEALTH_UNKNOWN
	end
	if health == math.huge or maxHealth == math.huge then
		return TEXT.HEALTH_INFINITE
	end
	if maxHealth <= 0 then
		return TEXT.HEALTH_UNKNOWN
	end
	return string.format(TEXT.HEALTH, health, maxHealth)
end

-- Nome para exibir: DisplayName do Humanoid (se preenchido) ou o nome do modelo
local function displayNameOf(model, humanoid)
	local name = humanoid and humanoid.DisplayName
	if name == nil or name == "" then
		return model.Name
	end
	return name
end

-- Congela uma tabela e todas as tabelas dentro dela (evita alteração acidental)
local function deepFreeze(value)
	if typeof(value) == "table" and not table.isfrozen(value) then
		table.freeze(value)
		for _, child in pairs(value) do
			deepFreeze(child)
		end
	end
	return value
end

-- Confere o CONFIG antes de qualquer módulo usá-lo. errors impedem a execução; warnings só avisam.
local REQUIRED_STATS = { "walkSpeed", "jumpPower", "jumpHeight", "fieldOfView" }

local function validateConfig(config)
	local errors, warnings = {}, {}
	local function expect(condition, message)
		if not condition then
			errors[#errors + 1] = message
		end
	end

	for _, statId in ipairs(REQUIRED_STATS) do
		expect(config.STATS[statId] ~= nil, "STATS." .. statId .. " não existe")
	end
	expect(config.STATS[config.JUMP.POWER] ~= nil and config.STATS[config.JUMP.HEIGHT] ~= nil, "JUMP deve apontar para ids existentes em STATS")
	for statId, stat in pairs(config.STATS) do
		local where = "STATS." .. statId
		expect(stat.target == "humanoid" or stat.target == "camera", where .. ".target deve ser 'humanoid' ou 'camera'")
		expect(type(stat.property) == "string", where .. ".property deve ser texto")
		expect(type(stat.min) == "number" and type(stat.max) == "number" and stat.min < stat.max, where .. ": min deve ser menor que max")
		expect(type(stat.step) == "number" and stat.step > 0, where .. ".step deve ser maior que 0")
		expect(type(stat.decimals) == "number" and stat.decimals >= 0 and stat.decimals == math.floor(stat.decimals), where .. ".decimals deve ser inteiro >= 0")
	end

	expect(type(config.PRESETS) == "table" and #config.PRESETS <= 4, "PRESETS deve ser uma lista com no máximo 4 itens")
	for index, preset in ipairs(config.PRESETS) do
		local where = "PRESETS[" .. index .. "]"
		expect(type(preset.label) == "string" and preset.label ~= "", where .. ".label deve ser texto")
		for key, value in pairs(preset) do
			if key ~= "label" then
				expect(config.STATS[key] ~= nil and type(value) == "number", where .. "." .. tostring(key) .. " deve ser um id de STATS com valor numérico")
			end
		end
	end

	local npc = config.NPC
	expect(type(npc.NPC_TAG) == "string", "NPC.NPC_TAG deve ser texto")
	expect(type(npc.ROOTS) == "table", "NPC.ROOTS deve ser uma lista de nomes")
	expect(type(npc.EXCLUDE_NAMES) == "table" and type(npc.EXCLUDE_TAGS) == "table", "NPC.EXCLUDE_NAMES e NPC.EXCLUDE_TAGS devem ser listas")
	expect(type(npc.EXCLUDE_ATTRIBUTE) == "string", "NPC.EXCLUDE_ATTRIBUTE deve ser texto")
	expect(type(npc.SCAN_BATCH) == "number" and npc.SCAN_BATCH >= 1, "NPC.SCAN_BATCH deve ser pelo menos 1")
	expect(type(npc.LIST_SIZE) == "number" and npc.LIST_SIZE >= 0 and npc.LIST_SIZE == math.floor(npc.LIST_SIZE), "NPC.LIST_SIZE deve ser inteiro >= 0")
	expect(npc.LIST_INTERVAL > 0, "NPC.LIST_INTERVAL deve ser maior que 0")
	expect(npc.MAX_DISTANCE > 0, "NPC.MAX_DISTANCE deve ser maior que 0")
	expect(npc.RANK_INTERVAL > 0, "NPC.RANK_INTERVAL deve ser maior que 0")
	expect(npc.MAX_HIGHLIGHTS >= 1, "NPC.MAX_HIGHLIGHTS deve ser pelo menos 1")
	expect(config.DETECTION.INTERVAL > 0, "DETECTION.INTERVAL deve ser maior que 0")
	expect(config.DETECTION.DISTANCE > 0, "DETECTION.DISTANCE deve ser maior que 0")
	expect(config.PERF.INTERVAL > 0, "PERF.INTERVAL deve ser maior que 0")
	expect(config.LAYOUT.REPEAT_INTERVAL > 0 and config.LAYOUT.REPEAT_DELAY >= 0, "LAYOUT.REPEAT_INTERVAL deve ser > 0 e REPEAT_DELAY >= 0")

	if npc.MAX_HIGHLIGHTS > 31 then
		warnings[#warnings + 1] = "NPC.MAX_HIGHLIGHTS acima de 31: o Roblox só desenha cerca de 31 Highlights ao mesmo tempo"
	end
	if type(npc.ROOTS) == "table" and #npc.ROOTS > 0 and npc.NPC_TAG ~= "" then
		warnings[#warnings + 1] = "NPC.ROOTS é ignorado quando NPC.NPC_TAG está definido"
	end
	return errors, warnings
end

-- Escreve uma propriedade sem derrubar o script; avisa uma vez por propriedade
local warnedProperties = {}
local function safeSet(target, property, value)
	local ok, err = pcall(function()
		target[property] = value
	end)
	if not ok and not warnedProperties[property] then
		warnedProperties[property] = true
		warn("[PainelBasico] não foi possível alterar " .. tostring(property) .. ": " .. tostring(err))
	end
	return ok
end

-- Valida o CONFIG antes de qualquer módulo usá-lo; depois congela
do
	local errors, warnings = validateConfig(CONFIG)
	for _, message in ipairs(warnings) do
		warn("[PainelBasico] " .. message)
	end
	if #errors > 0 then
		error("[PainelBasico] CONFIG inválido:\n- " .. table.concat(errors, "\n- "), 0)
	end
	deepFreeze(CONFIG)
end

--------------------------------------------------------------------
-- 4. ESTADO (única fonte de verdade da interface)
--   Chaves: (um id por atributo de STATS), jumpStat, hasOverrides,
--           npcEnabled, npcScanning, npcCount, npcHighlighted, npcList,
--           detectionEnabled, aimMouse, menuOpen, targetTitle, targetDetail,
--           perfEnabled, fps, ping, collapsed
--   Os sistemas escrevem aqui; a interface apenas lê e se redesenha.
--------------------------------------------------------------------
local State = {}
do
	local values = {}
	local subscribers = {}

	function State.get(key)
		return values[key]
	end

	-- Só notifica quando o valor muda de fato
	function State.set(key, value)
		if values[key] == value then
			return
		end
		values[key] = value
		local snapshot = {} -- cópia: um assinante pode se cancelar durante a notificação
		for index, callback in ipairs(subscribers) do
			snapshot[index] = callback
		end
		for _, callback in ipairs(snapshot) do
			callback(key, value)
		end
	end

	-- Retorna uma função que cancela a assinatura
	function State.subscribe(callback)
		subscribers[#subscribers + 1] = callback
		return function()
			for index, subscriber in ipairs(subscribers) do
				if subscriber == callback then
					table.remove(subscribers, index)
					break
				end
			end
		end
	end
end

--------------------------------------------------------------------
-- 5. PERSONAGEM E CÂMERA
--------------------------------------------------------------------

-- 5.1 Acompanha o personagem atual e seu Humanoid (spawn, morte, respawn, troca de Humanoid)
local CharacterTracker = { character = nil, humanoid = nil }
do
	local listeners = {}
	local characterMaid = createMaid()
	local moduleMaid = createMaid()

	local function publish(character, humanoid)
		CharacterTracker.character = character
		CharacterTracker.humanoid = humanoid
		local snapshot = {}
		for index, callback in ipairs(listeners) do
			snapshot[index] = callback
		end
		for _, callback in ipairs(snapshot) do
			callback(character, humanoid)
		end
	end

	-- Adota o Humanoid do personagem, se ainda não houver um adotado
	local function tryAdopt(character)
		if CharacterTracker.humanoid then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			publish(character, humanoid)
		end
	end

	local function bind(character)
		characterMaid.clean()
		publish(character, nil) -- o Humanoid pode já estar aí ou chegar depois

		characterMaid.give(character.ChildAdded:Connect(function(child)
			if child:IsA("Humanoid") then
				tryAdopt(character)
			end
		end))
		characterMaid.give(character.ChildRemoved:Connect(function(child)
			if child == CharacterTracker.humanoid then
				publish(character, nil)
				tryAdopt(character) -- existe outro Humanoid? adota
			end
		end))
		characterMaid.give(character.AncestryChanged:Connect(function()
			if character:IsDescendantOf(game) then
				tryAdopt(character)
			elseif CharacterTracker.humanoid then
				publish(character, nil)
			end
		end))
		tryAdopt(character)
	end

	local function unbind()
		characterMaid.clean()
		publish(nil, nil)
	end

	-- Recebe (character, humanoid) agora e a cada mudança. Retorna uma função para cancelar.
	function CharacterTracker.subscribe(callback)
		listeners[#listeners + 1] = callback
		callback(CharacterTracker.character, CharacterTracker.humanoid)
		return function()
			for index, listener in ipairs(listeners) do
				if listener == callback then
					table.remove(listeners, index)
					break
				end
			end
		end
	end

	function CharacterTracker.start()
		moduleMaid.give(player.CharacterAdded:Connect(bind))
		moduleMaid.give(player.CharacterRemoving:Connect(unbind))
		if player.Character then
			bind(player.Character)
		end
	end

	function CharacterTracker.stop()
		moduleMaid.clean()
		characterMaid.clean()
	end
end

-- 5.2 Velocidade, pulo e FOV (genérico: tudo vem de CONFIG.STATS)
--   O valor mostrado é SEMPRE o valor real da propriedade (lido do Humanoid/câmera).
--   O que o jogador escolhe fica em `overrides` (reaplicado após o respawn);
--   o valor original do jogo fica em `originals` (usado em "Restaurar padrões").
local Stats = {}
do
	local JUMP = CONFIG.JUMP
	local overrides = {}
	local originals = {}
	local originalSource = {} -- de qual Humanoid/câmera cada original foi lido
	local humanoidMaid = createMaid()
	local cameraMaid = createMaid()
	local moduleMaid = createMaid()
	local currentHumanoid = nil

	-- Ids dos atributos por alvo, em ordem estável (montados a partir do CONFIG)
	local humanoidStats, cameraStats = {}, {}
	for statId, definition in pairs(CONFIG.STATS) do
		local list = humanoidStats
		if definition.target == "camera" then
			list = cameraStats
		end
		list[#list + 1] = statId
	end
	table.sort(humanoidStats)
	table.sort(cameraStats)

	local function getTarget(definition)
		if definition.target == "camera" then
			return Workspace.CurrentCamera
		end
		return currentHumanoid
	end

	-- Valor real da propriedade, ou nil se o alvo não existe
	local function readStat(statId)
		local definition = CONFIG.STATS[statId]
		local target = getTarget(definition)
		if not target then
			return nil
		end
		return target[definition.property]
	end

	local function refreshOverridesFlag()
		State.set("hasOverrides", next(overrides) ~= nil)
	end

	-- Guarda o valor do jogo uma vez por Humanoid/câmera, antes de aplicarmos qualquer ajuste
	local function captureOriginal(statId)
		local definition = CONFIG.STATS[statId]
		local target = getTarget(definition)
		if target and originalSource[statId] ~= target then
			originalSource[statId] = target
			originals[statId] = target[definition.property]
		end
	end

	local function syncHumanoidStats()
		for _, statId in ipairs(humanoidStats) do
			State.set(statId, readStat(statId))
		end
		-- Qual pulo vale depende da configuração do Humanoid (UseJumpPower)
		if currentHumanoid and not currentHumanoid.UseJumpPower then
			State.set("jumpStat", JUMP.HEIGHT)
		else
			State.set("jumpStat", JUMP.POWER)
		end
	end

	local function syncCamera()
		for _, statId in ipairs(cameraStats) do
			State.set(statId, readStat(statId))
		end
	end

	local function applyOverride(statId)
		local value = overrides[statId]
		local definition = CONFIG.STATS[statId]
		local target = getTarget(definition)
		if value ~= nil and target then
			safeSet(target, definition.property, value)
		end
	end

	local function onHumanoidChanged(_, humanoid)
		humanoidMaid.clean()
		currentHumanoid = humanoid
		if humanoid then
			humanoidMaid.give(humanoid:GetPropertyChangedSignal("UseJumpPower"):Connect(syncHumanoidStats))
			for _, statId in ipairs(humanoidStats) do
				humanoidMaid.give(humanoid:GetPropertyChangedSignal(CONFIG.STATS[statId].property):Connect(syncHumanoidStats))
			end
			for _, statId in ipairs(humanoidStats) do
				captureOriginal(statId)
			end
			for _, statId in ipairs(humanoidStats) do
				applyOverride(statId)
			end
		end
		syncHumanoidStats()
	end

	local function bindCamera()
		cameraMaid.clean()
		local camera = Workspace.CurrentCamera
		if camera then
			for _, statId in ipairs(cameraStats) do
				cameraMaid.give(camera:GetPropertyChangedSignal(CONFIG.STATS[statId].property):Connect(syncCamera))
				captureOriginal(statId)
				applyOverride(statId)
			end
		end
		syncCamera()
	end

	function Stats.start()
		moduleMaid.give(CharacterTracker.subscribe(onHumanoidChanged))
		moduleMaid.give(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera))
		bindCamera()
		refreshOverridesFlag()
	end

	-- Qual dos dois pulos está valendo agora
	function Stats.activeJumpStat()
		return State.get("jumpStat") or JUMP.POWER
	end

	-- direction: -1 (botão [-]) ou 1 (botão [+])
	function Stats.step(statId, direction)
		local definition = CONFIG.STATS[statId]
		local current = readStat(statId)
		if not definition or current == nil then
			return -- sem personagem/câmera no momento
		end
		if (direction > 0 and current >= definition.max) or (direction < 0 and current <= definition.min) then
			return -- já está no limite
		end

		local value = round(current + direction * definition.step, definition.decimals)
		value = math.clamp(value, definition.min, definition.max)
		if safeSet(getTarget(definition), definition.property, value) then
			overrides[statId] = value
			refreshOverridesFlag()
		end
		State.set(statId, readStat(statId)) -- atualiza a interface na hora
	end

	-- Aplica uma predefinição do CONFIG.PRESETS (valores limitados por min/max)
	function Stats.applyPreset(preset)
		local jumpId = Stats.activeJumpStat()
		for statId, definition in pairs(CONFIG.STATS) do
			local value = preset[statId]
			local isJump = statId == JUMP.POWER or statId == JUMP.HEIGHT
			if value ~= nil and (not isJump or statId == jumpId) then
				local target = getTarget(definition)
				if target then
					value = math.clamp(value, definition.min, definition.max)
					if safeSet(target, definition.property, value) then
						overrides[statId] = value
					end
				end
			end
		end
		refreshOverridesFlag()
		syncHumanoidStats()
		syncCamera()
	end

	-- Devolve ao jogo os valores originais e esquece os ajustes
	function Stats.restoreAll()
		for statId in pairs(overrides) do
			local definition = CONFIG.STATS[statId]
			local target = getTarget(definition)
			if target and originals[statId] ~= nil then
				safeSet(target, definition.property, originals[statId])
			end
			overrides[statId] = nil
		end
		refreshOverridesFlag()
		syncHumanoidStats()
		syncCamera()
	end

	function Stats.stop()
		moduleMaid.clean()
		humanoidMaid.clean()
		cameraMaid.clean()
	end
end

--------------------------------------------------------------------
-- 6. NPCs (identificação, destaque e lista)
--   Por eventos: varredura inicial em lotes (um por frame) + sinais de entrada/saída.
--   Se o jogo marca seus NPCs com uma tag, usa os sinais da CollectionService (mais leve).
--   Desligado = nenhuma conexão, nenhum Highlight, nenhum processamento.
--------------------------------------------------------------------
local Npcs = {}
do
	local settings = CONFIG.NPC
	local TEXT = CONFIG.TEXT
	local entries = {} -- [Model] = { id, model, highlight, distance }
	local count = 0
	local nextId = 0
	local enabled = nil -- nil = ainda não inicializado
	local stopped = false
	local queued = false
	local maid = createMaid() -- conexões enquanto ligado
	local moduleMaid = createMaid()
	local playerMaids = {} -- [Player] = Maid
	local excludedNames = {}
	local scanConnection = nil
	local rankTicker
	local listTicker

	local function byDistance(a, b)
		if a.distance ~= b.distance then
			return a.distance < b.distance
		end
		return a.id < b.id
	end

	-- Ponto de referência das distâncias: o personagem (se existir) ou a câmera
	local function referencePosition()
		local humanoid = CharacterTracker.humanoid
		local rootPart = humanoid and humanoid.RootPart
		if rootPart then
			return rootPart.Position
		end
		local camera = Workspace.CurrentCamera
		if camera then
			return camera.CFrame.Position
		end
		return nil
	end

	local function distanceTo(entry, origin)
		if origin then
			return (entry.model:GetPivot().Position - origin).Magnitude
		end
		return 0
	end

	local function removeHighlight(entry)
		if entry.highlight then
			entry.highlight:Destroy()
			entry.highlight = nil
		end
	end

	-- Nunca cria dois Highlights para o mesmo NPC
	local function ensureHighlight(entry)
		if entry.highlight and entry.highlight.Parent then
			return
		end
		local highlight = create("Highlight", {
			Name = settings.HIGHLIGHT_NAME,
			FillColor = settings.FILL_COLOR,
			FillTransparency = settings.FILL_TRANSPARENCY,
			OutlineColor = settings.OUTLINE_COLOR,
			OutlineTransparency = settings.OUTLINE_TRANSPARENCY,
			DepthMode = settings.DEPTH_MODE,
		}, entry.model) -- pai = modelo: o destaque envolve o NPC inteiro
		CollectionService:AddTag(highlight, settings.HIGHLIGHT_TAG)
		entry.highlight = highlight
	end

	-- Decide quem recebe Highlight: os mais próximos, até o limite do Roblox e até MAX_DISTANCE
	local function rebalance()
		queued = false
		if not enabled then
			return
		end

		local list = {}
		for model, entry in pairs(entries) do
			if model:IsDescendantOf(Workspace) then
				list[#list + 1] = entry
			else -- o modelo saiu do Workspace sem aviso (ex.: tag): limpa
				removeHighlight(entry)
				entries[model] = nil
				count = count - 1
			end
		end

		local limit = settings.MAX_HIGHLIGHTS
		local maxDistance = settings.MAX_DISTANCE
		local needsRanking = #list > limit or maxDistance < math.huge
		if needsRanking then
			local origin = referencePosition()
			for _, entry in ipairs(list) do
				entry.distance = distanceTo(entry, origin)
			end
			table.sort(list, byDistance)
		end

		local highlighted = 0
		for index, entry in ipairs(list) do
			if index <= limit and entry.distance <= maxDistance then
				ensureHighlight(entry)
				highlighted = highlighted + 1
			else
				removeHighlight(entry)
			end
		end

		State.set("npcCount", count)
		State.set("npcHighlighted", highlighted)

		if needsRanking then
			rankTicker.start()
		else
			rankTicker.stop()
		end
	end

	-- Agrupa várias mudanças seguidas em um único rebalance
	local function queueRebalance()
		if queued then
			return
		end
		queued = true
		task.defer(rebalance)
	end

	rankTicker = createTicker(settings.RANK_INTERVAL, rebalance, false, "PainelBasico.ranking")

	-- Lista dos NPCs mais próximos, publicada como texto (uma linha por NPC)
	local function buildList()
		local list = {}
		local hasDead = false
		for model, entry in pairs(entries) do
			if model:IsDescendantOf(Workspace) then
				list[#list + 1] = entry
			else
				hasDead = true
			end
		end
		if hasDead then
			queueRebalance() -- limpa entradas de modelos que sumiram sem aviso
		end
		local origin = referencePosition()
		for _, entry in ipairs(list) do
			entry.distance = distanceTo(entry, origin)
		end
		table.sort(list, byDistance)

		local lines = {}
		for index = 1, math.min(#list, settings.LIST_SIZE) do
			local entry = list[index]
			local humanoid = entry.model:FindFirstChildOfClass("Humanoid")
			local text = displayNameOf(entry.model, humanoid)
			if humanoid then
				text = text .. " · " .. formatHealth(humanoid)
			end
			lines[index] = text .. " · " .. string.format(TEXT.DISTANCE, entry.distance)
		end
		State.set("npcList", table.concat(lines, "\n"))
	end

	listTicker = createTicker(settings.LIST_INTERVAL, buildList, true, "PainelBasico.lista")

	-- A lista só é atualizada com os NPCs ligados e o painel aberto
	local function refreshListTicker()
		if enabled == true and settings.LIST_SIZE > 0 and State.get("collapsed") ~= true and not stopped then
			listTicker.start()
		else
			listTicker.stop()
		end
	end

	-- Filtros avaliados quando o NPC é encontrado
	local function isExcluded(model)
		if excludedNames[model.Name] then
			return true
		end
		for _, tag in ipairs(settings.EXCLUDE_TAGS) do
			if CollectionService:HasTag(model, tag) then
				return true
			end
		end
		local attribute = settings.EXCLUDE_ATTRIBUTE
		if attribute ~= "" then
			local value = model:GetAttribute(attribute)
			return value ~= nil and value ~= false
		end
		return false
	end

	local function registerModel(model)
		-- só modelos que estão no Workspace (tags também podem estar em moldes no ReplicatedStorage)
		if model == Workspace or not model:IsA("Model") or not model:IsDescendantOf(Workspace) then
			return
		end
		if entries[model] or Players:GetPlayerFromCharacter(model) or isExcluded(model) then
			return -- já registrado, personagem de jogador ou filtrado
		end
		nextId = nextId + 1
		entries[model] = { id = nextId, model = model, highlight = nil, distance = 0 }
		count = count + 1
		queueRebalance()
	end

	local function registerIfHumanoid(instance)
		if instance:IsA("Humanoid") and instance.Parent then
			registerModel(instance.Parent)
		end
	end

	local function unregister(model)
		local entry = entries[model]
		if not entry then
			return
		end
		removeHighlight(entry)
		entries[model] = nil
		count = count - 1
		queueRebalance()
	end

	-- Se um modelo virar personagem de jogador depois de registrado, ele deixa de ser NPC.
	-- Cada jogador tem seu próprio Maid, limpo quando ele sai.
	local function unwatchPlayer(otherPlayer)
		local playerMaid = playerMaids[otherPlayer]
		if playerMaid then
			playerMaid.clean()
			playerMaids[otherPlayer] = nil
		end
	end

	local function watchPlayer(otherPlayer)
		unwatchPlayer(otherPlayer) -- nunca duplica conexões
		local playerMaid = createMaid()
		playerMaids[otherPlayer] = playerMaid
		playerMaid.give(otherPlayer.CharacterAdded:Connect(unregister))
		if otherPlayer.Character then
			unregister(otherPlayer.Character)
		end
	end

	local function stopScan()
		if scanConnection then
			scanConnection:Disconnect()
			scanConnection = nil
		end
		State.set("npcScanning", false)
	end

	-- Examina `items` em lotes (um por frame) para não travar mapas grandes
	local function scanInBatches(items, handler)
		stopScan()
		local total = #items
		if total == 0 then
			return
		end
		local index = 1
		State.set("npcScanning", true)
		scanConnection = RunService.Heartbeat:Connect(function()
			local ok, err = pcall(function()
				local last = math.min(index + settings.SCAN_BATCH - 1, total)
				for position = index, last do
					handler(items[position])
				end
				index = last + 1
			end)
			if not ok then
				warn("[PainelBasico] erro na varredura de NPCs: " .. tostring(err))
				index = total + 1
			end
			if index > total then
				stopScan()
			end
		end)
	end

	-- Pastas onde procurar (Workspace inteiro se ROOTS estiver vazio)
	local function resolveRoots()
		if #settings.ROOTS == 0 then
			return { Workspace }
		end
		local roots = {}
		for _, name in ipairs(settings.ROOTS) do
			local root = Workspace:FindFirstChild(name)
			if root then
				roots[#roots + 1] = root
			else
				warn("[PainelBasico] pasta de NPCs não encontrada em Workspace: " .. name)
			end
		end
		return roots
	end

	local function connectHumanoidEvents(root)
		maid.give(root.DescendantAdded:Connect(registerIfHumanoid))
		maid.give(root.DescendantRemoving:Connect(function(descendant)
			if descendant:IsA("Humanoid") and descendant.Parent then
				unregister(descendant.Parent)
			end
		end))
	end

	-- Remove Highlights que sobraram de uma execução anterior do script
	function Npcs.cleanupStale()
		for _, instance in ipairs(CollectionService:GetTagged(settings.HIGHLIGHT_TAG)) do
			instance:Destroy()
		end
	end

	function Npcs.start()
		moduleMaid.give(State.subscribe(function(key)
			if key == "collapsed" then
				refreshListTicker()
			end
		end))
	end

	function Npcs.setEnabled(value)
		if value == enabled then
			return
		end
		enabled = value
		State.set("npcEnabled", value)

		if value then
			Npcs.cleanupStale()
			excludedNames = {}
			for _, name in ipairs(settings.EXCLUDE_NAMES) do
				excludedNames[name] = true
			end

			local items = {}
			local handler = registerIfHumanoid
			local tag = settings.NPC_TAG
			if tag ~= "" then
				-- o jogo marca seus NPCs: só eles geram eventos (nada de olhar o Workspace inteiro)
				maid.give(CollectionService:GetInstanceAddedSignal(tag):Connect(registerModel))
				maid.give(CollectionService:GetInstanceRemovedSignal(tag):Connect(unregister))
				items = CollectionService:GetTagged(tag)
				handler = registerModel
			else
				for _, root in ipairs(resolveRoots()) do
					connectHumanoidEvents(root)
					for _, descendant in ipairs(root:GetDescendants()) do
						items[#items + 1] = descendant
					end
				end
			end

			maid.give(Players.PlayerAdded:Connect(watchPlayer))
			maid.give(Players.PlayerRemoving:Connect(unwatchPlayer))
			for _, otherPlayer in ipairs(Players:GetPlayers()) do
				watchPlayer(otherPlayer)
			end
			scanInBatches(items, handler)
			queueRebalance()
		else
			maid.clean()
			for otherPlayer in pairs(playerMaids) do
				unwatchPlayer(otherPlayer)
			end
			stopScan()
			rankTicker.stop()
			for model, entry in pairs(entries) do
				removeHighlight(entry)
				entries[model] = nil
			end
			count = 0
			State.set("npcCount", 0)
			State.set("npcHighlighted", 0)
			State.set("npcList", "")
		end
		refreshListTicker()
	end

	function Npcs.toggle()
		Npcs.setEnabled(not enabled)
	end

	function Npcs.stop()
		stopped = true
		moduleMaid.clean()
		Npcs.setEnabled(false)
	end
end

--------------------------------------------------------------------
-- 7. DETECÇÃO DE OBJETOS (raycast do centro da câmera ou do mouse)
--------------------------------------------------------------------
local Detector = {}
do
	local settings = CONFIG.DETECTION
	local TEXT = CONFIG.TEXT
	local enabled = nil -- nil = ainda não inicializado
	local stopped = false
	local moduleMaid = createMaid()
	local ticker

	-- Um único RaycastParams reaproveitado; só o filtro muda quando o personagem muda
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = settings.IGNORE_WATER
	rayParams.RespectCanCollide = settings.RESPECT_CAN_COLLIDE

	local function setTarget(title, detail)
		State.set("targetTitle", title)
		State.set("targetDetail", detail)
	end

	-- Sobe pelos modelos pais até achar um com Humanoid (NPC ou jogador)
	local function findHumanoidModel(instance)
		local model = instance:FindFirstAncestorOfClass("Model")
		while model do
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			if humanoid then
				return model, humanoid
			end
			model = model:FindFirstAncestorOfClass("Model")
		end
		return nil, nil
	end

	local function describe(result)
		local hit = result.Instance

		-- Distância a partir do personagem (se existir); senão, a partir da câmera
		local distance = result.Distance
		local myHumanoid = CharacterTracker.humanoid
		local rootPart = myHumanoid and myHumanoid.RootPart
		if rootPart then
			distance = (result.Position - rootPart.Position).Magnitude
		end
		local distanceText = string.format(TEXT.DISTANCE, distance)

		local model, humanoid = findHumanoidModel(hit)
		if model then
			local owner = Players:GetPlayerFromCharacter(model)
			local title
			if owner then
				title = TEXT.KIND_PLAYER .. " · " .. owner.DisplayName
			else
				title = TEXT.KIND_NPC .. " · " .. displayNameOf(model, humanoid)
			end
			setTarget(title, formatHealth(humanoid) .. " · " .. distanceText)
		elseif hit:IsA("Terrain") then
			setTarget(TEXT.KIND_TERRAIN .. " · " .. result.Material.Name, distanceText)
		else
			local name = hit.Name
			local parentModel = hit:FindFirstAncestorOfClass("Model")
			if parentModel then
				name = parentModel.Name .. " / " .. hit.Name
			end
			setTarget(TEXT.KIND_OBJECT .. " · " .. name, hit.ClassName .. " · " .. distanceText)
		end
	end

	-- Origem e direção do raio: centro da câmera (padrão) ou posição do mouse
	local function getRay(camera)
		if State.get("aimMouse") then
			local location = UserInputService:GetMouseLocation()
			local ray = camera:ViewportPointToRay(location.X, location.Y)
			return ray.Origin, ray.Direction * settings.DISTANCE
		end
		local cframe = camera.CFrame
		return cframe.Position, cframe.LookVector * settings.DISTANCE
	end

	local function tick()
		local camera = Workspace.CurrentCamera
		if not camera then
			setTarget(TEXT.NO_CAMERA, "")
			return
		end
		local origin, direction = getRay(camera)
		local result = Workspace:Raycast(origin, direction, rayParams)
		if result then
			describe(result)
		else
			setTarget(TEXT.NOTHING, "")
		end
	end

	ticker = createTicker(settings.INTERVAL, tick, true, "PainelBasico.deteccao")

	-- O raycast só roda se a detecção estiver ligada, o painel aberto e o menu do Roblox fechado
	local function refreshTicker()
		if enabled and State.get("collapsed") ~= true and State.get("menuOpen") ~= true and not stopped then
			ticker.start()
		else
			ticker.stop()
		end
	end

	function Detector.start()
		moduleMaid.give(CharacterTracker.subscribe(function(character)
			if character then
				rayParams.FilterDescendantsInstances = { character } -- ignora o próprio personagem
			else
				rayParams.FilterDescendantsInstances = {}
			end
		end))
		State.set("menuOpen", GuiService.MenuIsOpen)
		moduleMaid.give(GuiService.MenuOpened:Connect(function()
			State.set("menuOpen", true)
		end))
		moduleMaid.give(GuiService.MenuClosed:Connect(function()
			State.set("menuOpen", false)
		end))
		moduleMaid.give(State.subscribe(function(key)
			if key == "collapsed" or key == "menuOpen" then
				refreshTicker()
			end
		end))
	end

	function Detector.setEnabled(value)
		if value == enabled then
			return
		end
		enabled = value
		State.set("detectionEnabled", value)
		if not value then
			setTarget(TEXT.DETECTION_OFF, "")
		end
		refreshTicker()
	end

	function Detector.toggle()
		Detector.setEnabled(not enabled)
	end

	function Detector.toggleAim()
		State.set("aimMouse", not State.get("aimMouse"))
	end

	function Detector.stop()
		stopped = true
		ticker.stop()
		moduleMaid.clean()
	end
end

--------------------------------------------------------------------
-- 8. DESEMPENHO (FPS e ping, opcional)
--   Só mede com o recurso ligado e o painel aberto.
--------------------------------------------------------------------
local Perf = {}
do
	local settings = CONFIG.PERF
	local enabled = nil -- nil = ainda não inicializado
	local stopped = false
	local connection = nil
	local moduleMaid = createMaid()
	local frames = 0
	local elapsed = 0

	-- Ping em ms pelo serviço Stats; nil se a estatística não existir (ex.: Studio solo)
	local function readPing()
		local ok, value = pcall(function()
			return StatsService.Network.ServerStatsItem["Data Ping"]:GetValue()
		end)
		if ok and type(value) == "number" then
			return math.floor(value + 0.5)
		end
		return nil
	end

	local function onFrame(deltaTime)
		frames = frames + 1
		elapsed = elapsed + deltaTime
		if elapsed >= settings.INTERVAL then
			State.set("fps", math.floor(frames / elapsed + 0.5))
			State.set("ping", readPing())
			frames = 0
			elapsed = 0
		end
	end

	local function refresh()
		local shouldRun = enabled == true and State.get("collapsed") ~= true and not stopped
		if shouldRun and not connection then
			frames = 0
			elapsed = 0
			connection = RunService.Heartbeat:Connect(onFrame)
		elseif not shouldRun and connection then
			connection:Disconnect()
			connection = nil
		end
	end

	function Perf.start()
		moduleMaid.give(State.subscribe(function(key)
			if key == "collapsed" then
				refresh()
			end
		end))
	end

	function Perf.setEnabled(value)
		if value == enabled then
			return
		end
		enabled = value
		State.set("perfEnabled", value)
		if not value then
			State.set("fps", nil)
			State.set("ping", nil)
		end
		refresh()
	end

	function Perf.toggle()
		Perf.setEnabled(not enabled)
	end

	function Perf.stop()
		stopped = true
		refresh()
		moduleMaid.clean()
	end
end

--------------------------------------------------------------------
-- 9. INTERFACE (painel arrastável e responsivo)
--------------------------------------------------------------------
local Panel = {}
do
	local THEME = CONFIG.THEME
	local TEXT = CONFIG.TEXT
	local LAYOUT = CONFIG.LAYOUT

	local isTouch = UserInputService.TouchEnabled
	local function pick(pair)
		if isTouch then
			return pair.TOUCH
		end
		return pair.DESKTOP
	end

	local ROW = pick(LAYOUT.ROW_HEIGHT)
	local HEADER = pick(LAYOUT.HEADER_HEIGHT)
	local TEXT_SIZE = pick(LAYOUT.TEXT_SIZE)
	local WIDTH = pick(LAYOUT.PANEL_WIDTH)
	local MARGIN = LAYOUT.MARGIN
	local PADDING = LAYOUT.PADDING
	local GAP = LAYOUT.GAP
	local SMALL_GAP = 4

	local gui, container, panel, body, bodyList, collapseButton
	local placed = false
	local destroyed = false
	local cancelSubscription = nil
	local lastAvailable = nil -- tamanho da tela no último layout
	local positionRatio = { x = 0, y = 0 } -- posição do painel em fração da tela
	local views = {} -- [chave do estado] = { funções que redesenham }

	----- Redesenho orientado a estado -----

	-- Registra uma função de desenho e a executa já (para sincronizar com o estado atual)
	local function bindView(keys, render)
		for _, key in ipairs(keys) do
			views[key] = views[key] or {}
			table.insert(views[key], render)
		end
		render()
	end

	----- Criação de elementos -----

	local function addCorner(instance, radius)
		create("UICorner", { CornerRadius = radius or UDim.new(0, 8) }, instance)
	end

	local function addStroke(instance)
		create("UIStroke", {
			Color = THEME.STROKE,
			Thickness = 1,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, instance)
	end

	local function newLabel(parent, props)
		return create("TextLabel", merge({
			BackgroundTransparency = 1,
			Font = THEME.FONT,
			TextSize = TEXT_SIZE,
			TextColor3 = THEME.TEXT,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Text = "",
		}, props), parent)
	end

	local function newButton(parent, props)
		local button = create("TextButton", merge({
			BackgroundColor3 = THEME.SURFACE,
			BorderSizePixel = 0,
			AutoButtonColor = true,
			Font = THEME.FONT_BOLD,
			TextSize = TEXT_SIZE + 4,
			TextColor3 = THEME.TEXT,
			Text = "",
		}, props), parent)
		addCorner(button)
		return button
	end

	local function setButtonEnabled(button, isEnabled)
		button.AutoButtonColor = isEnabled
		button.TextColor3 = isEnabled and THEME.TEXT or THEME.DISABLED
		button.BackgroundTransparency = isEnabled and 0 or 0.5
	end

	----- Posição e tamanho -----

	-- Mantém o painel inteiro dentro da tela
	local function clampOffset(x, y)
		local available = container.AbsoluteSize
		local size = panel.AbsoluteSize
		local maxX = math.max(MARGIN, available.X - size.X - MARGIN)
		local maxY = math.max(MARGIN, available.Y - size.Y - MARGIN)
		return math.floor(math.clamp(x, MARGIN, maxX) + 0.5), math.floor(math.clamp(y, MARGIN, maxY) + 0.5)
	end

	local function clampPosition()
		if destroyed or not placed then
			return
		end
		local x, y = clampOffset(panel.Position.X.Offset, panel.Position.Y.Offset)
		panel.Position = UDim2.fromOffset(x, y)
	end

	-- Guarda a posição como fração da tela, para mantê-la ao girar/redimensionar
	local function rememberPosition()
		local available = container.AbsoluteSize
		if available.X > 0 and available.Y > 0 then
			positionRatio.x = panel.Position.X.Offset / available.X
			positionRatio.y = panel.Position.Y.Offset / available.Y
		end
	end

	-- Ajusta largura e altura da área rolável à tela atual; na 1ª vez, posiciona o painel
	local function layout()
		if destroyed then
			return
		end
		local available = container.AbsoluteSize
		if available.X <= 0 or available.Y <= 0 then
			return
		end

		local width = math.max(math.min(WIDTH, available.X - 2 * MARGIN), 160)
		panel.Size = UDim2.fromOffset(width, 0)

		local chrome = 2 * PADDING + HEADER + GAP
		local maxBody = math.max(available.Y - 2 * MARGIN - chrome, LAYOUT.MIN_BODY_HEIGHT)
		body.Size = UDim2.new(1, 0, 0, math.min(bodyList.AbsoluteContentSize.Y, maxBody))

		if not placed then
			placed = true
			panel.AnchorPoint = Vector2.new(0, 0)
			panel.Position = UDim2.fromOffset(math.max(available.X - width - MARGIN, MARGIN), MARGIN)
			rememberPosition()
		elseif lastAvailable and (lastAvailable.X ~= available.X or lastAvailable.Y ~= available.Y) then
			-- a tela mudou: reposiciona pela fração guardada (e reenquadra se não couber)
			local x, y = clampOffset(positionRatio.x * available.X, positionRatio.y * available.Y)
			panel.Position = UDim2.fromOffset(x, y)
		end
		lastAvailable = available
	end

	----- Arrastar (mouse e toque) -----

	local function enableDragging(handle)
		local dragInput = nil
		local pointerStart = Vector2.new(0, 0)
		local panelStart = Vector2.new(0, 0)
		local moveConnection = nil
		local endConnection = nil
		local touchMoveInput = nil -- objeto de toque visto sobre a alça (reforço de compatibilidade)

		local function stopDragging()
			if dragInput then
				rememberPosition() -- a nova posição passa a ser a referência
			end
			dragInput = nil
			if moveConnection then
				moveConnection:Disconnect()
				moveConnection = nil
			end
			if endConnection then
				endConnection:Disconnect()
				endConnection = nil
			end
		end

		handle.InputChanged:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				touchMoveInput = input
			end
		end)

		handle.InputBegan:Connect(function(input)
			local inputType = input.UserInputType
			local isMouse = inputType == Enum.UserInputType.MouseButton1
			if dragInput or not placed or not (isMouse or inputType == Enum.UserInputType.Touch) then
				return
			end

			dragInput = input
			pointerStart = Vector2.new(input.Position.X, input.Position.Y)
			panelStart = Vector2.new(panel.Position.X.Offset, panel.Position.Y.Offset)

			-- Conexões só existem durante o arrasto
			moveConnection = UserInputService.InputChanged:Connect(function(changed)
				if not dragInput then
					return
				end
				local isMove
				if isMouse then
					isMove = changed.UserInputType == Enum.UserInputType.MouseMovement
					if isMove and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
						stopDragging() -- soltou o botão fora da janela
						return
					end
				else
					isMove = changed == dragInput or changed == touchMoveInput
				end
				if isMove then
					local current = Vector2.new(changed.Position.X, changed.Position.Y)
					local delta = current - pointerStart
					local x, y = clampOffset(panelStart.X + delta.X, panelStart.Y + delta.Y)
					panel.Position = UDim2.fromOffset(x, y)
				end
			end)

			endConnection = UserInputService.InputEnded:Connect(function(ended)
				if ended == dragInput or (isMouse and ended.UserInputType == Enum.UserInputType.MouseButton1) then
					stopDragging()
				end
			end)
		end)
	end

	----- Montagem do painel -----

	local function buildSkeleton()
		gui = create("ScreenGui", {
			Name = CONFIG.GUI_NAME,
			ResetOnSpawn = false, -- não some quando o personagem renasce
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			DisplayOrder = CONFIG.DISPLAY_ORDER,
		}, nil)

		-- Área de referência: ocupa a tela útil (respeita notch/barra superior)
		container = create("Frame", {
			Name = "Container",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
		}, gui)

		panel = create("Frame", {
			Name = "Painel",
			Active = true, -- evita que toques no painel movam a câmera do jogo
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -MARGIN, 0, MARGIN),
			Size = UDim2.fromOffset(WIDTH, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = THEME.PANEL,
			BackgroundTransparency = 0.05,
			BorderSizePixel = 0,
		}, container)
		addCorner(panel, UDim.new(0, 12))
		addStroke(panel)
		create("UIPadding", {
			PaddingTop = UDim.new(0, PADDING),
			PaddingBottom = UDim.new(0, PADDING),
			PaddingLeft = UDim.new(0, PADDING),
			PaddingRight = UDim.new(0, PADDING),
		}, panel)
		create("UIListLayout", {
			Padding = UDim.new(0, GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}, panel)

		-- Cabeçalho: título (área de arrastar) + botão de recolher
		local header = create("Frame", {
			Name = "Cabecalho",
			LayoutOrder = 1,
			Size = UDim2.new(1, 0, 0, HEADER),
			BackgroundColor3 = THEME.SURFACE,
			BorderSizePixel = 0,
		}, panel)
		addCorner(header)

		local dragArea = create("Frame", {
			Name = "AreaDeArrastar",
			Active = true,
			Size = UDim2.new(1, -HEADER, 1, 0),
			BackgroundTransparency = 1,
		}, header)
		newLabel(dragArea, {
			Text = TEXT.TITLE,
			Font = THEME.FONT_BOLD,
			TextSize = TEXT_SIZE + 2,
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(1, -60, 1, 0),
		})
		newLabel(dragArea, {
			Text = "v" .. CONFIG.VERSION,
			TextSize = TEXT_SIZE - 2,
			TextColor3 = THEME.MUTED,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 0),
			Size = UDim2.new(0, 40, 1, 0),
		})
		enableDragging(dragArea)

		collapseButton = newButton(header, {
			Name = "Recolher",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -4, 0.5, 0),
			Size = UDim2.fromOffset(HEADER - 8, HEADER - 8),
			BackgroundColor3 = THEME.PANEL,
		})

		-- Corpo rolável (a altura é limitada à tela em layout())
		body = create("ScrollingFrame", {
			Name = "Corpo",
			LayoutOrder = 2,
			Size = UDim2.new(1, 0, 0, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = THEME.STROKE,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			CanvasSize = UDim2.new(0, 0, 0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, panel)
		bodyList = create("UIListLayout", {
			Padding = UDim.new(0, GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}, body)
	end

	-- Botão de passo: clique simples + repetição ao segurar (mouse ou toque)
	local function connectStepButton(button, onStep)
		local pressStart = nil
		local suppressUntil = 0
		local releaseConnection = nil
		local repeatTicker

		local function release()
			pressStart = nil
			repeatTicker.stop()
			if releaseConnection then
				releaseConnection:Disconnect()
				releaseConnection = nil
			end
		end

		repeatTicker = createTicker(LAYOUT.REPEAT_INTERVAL, function()
			if pressStart and os.clock() - pressStart >= LAYOUT.REPEAT_DELAY then
				-- o clique que o Roblox dispara ao soltar não deve somar mais um passo
				suppressUntil = os.clock() + LAYOUT.REPEAT_SUPPRESS
				onStep()
			end
		end, false)

		button.InputBegan:Connect(function(input)
			local inputType = input.UserInputType
			if inputType ~= Enum.UserInputType.MouseButton1 and inputType ~= Enum.UserInputType.Touch then
				return
			end
			release()
			pressStart = os.clock()
			repeatTicker.start()
			releaseConnection = UserInputService.InputEnded:Connect(function(ended)
				local endedType = ended.UserInputType
				if endedType == Enum.UserInputType.MouseButton1 or endedType == Enum.UserInputType.Touch then
					release()
				end
			end)
		end)

		button.Activated:Connect(function()
			if os.clock() < suppressUntil then
				return
			end
			onStep()
		end)
	end

	local function buildBody()
		local order = 0
		local function nextOrder()
			order = order + 1
			return order
		end

		local function addSection(text)
			newLabel(body, {
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, LAYOUT.SECTION_HEIGHT),
				Text = text,
				Font = THEME.FONT_BOLD,
				TextSize = TEXT_SIZE - 2,
				TextColor3 = THEME.MUTED,
			})
		end

		-- Linha de texto pequeno que se redesenha com o estado
		local function addStatus(name, keys, buildText)
			local label = newLabel(body, {
				Name = name,
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, LAYOUT.STATUS_HEIGHT),
				TextSize = TEXT_SIZE - 1,
				TextColor3 = THEME.MUTED,
			})
			bindView(keys, function()
				setText(label, buildText())
			end)
		end

		-- Linha: nome | valor | [-] [+]. getStatId permite trocar o atributo (pulo força/altura)
		local function addStepper(rowName, getStatId, keys)
			local row = create("Frame", {
				Name = rowName,
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, ROW),
				BackgroundTransparency = 1,
			}, body)

			local valueWidth = LAYOUT.VALUE_WIDTH
			local name = newLabel(row, {
				Font = THEME.FONT_MEDIUM,
				Size = UDim2.new(1, -(valueWidth + 2 * ROW + 3 * SMALL_GAP), 1, 0),
			})
			local value = newLabel(row, {
				Font = THEME.FONT_BOLD,
				TextXAlignment = Enum.TextXAlignment.Right,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -(2 * ROW + 2 * SMALL_GAP), 0, 0),
				Size = UDim2.new(0, valueWidth, 1, 0),
			})
			local minus = newButton(row, {
				Text = "-",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -(ROW + SMALL_GAP), 0, 0),
				Size = UDim2.fromOffset(ROW, ROW),
			})
			local plus = newButton(row, {
				Text = "+",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, 0, 0, 0),
				Size = UDim2.fromOffset(ROW, ROW),
			})

			bindView(keys, function()
				local statId = getStatId()
				local definition = CONFIG.STATS[statId]
				local current = State.get(statId)
				setText(name, definition.label)
				if current == nil then
					setText(value, TEXT.NO_VALUE)
				else
					setText(value, formatNumber(current, definition.decimals))
				end
				setButtonEnabled(minus, current ~= nil and current > definition.min)
				setButtonEnabled(plus, current ~= nil and current < definition.max)
			end)

			connectStepButton(minus, function()
				Stats.step(getStatId(), -1)
			end)
			connectStepButton(plus, function()
				Stats.step(getStatId(), 1)
			end)
		end

		local knobOff = UDim2.new(0, LAYOUT.KNOB_OFFSET, 0.5, 0)
		local knobOn = UDim2.new(0, LAYOUT.SWITCH_WIDTH - LAYOUT.KNOB_SIZE - LAYOUT.KNOB_OFFSET, 0.5, 0)

		-- Botão liga/desliga com indicador (pílula azul = ligado)
		local function addSwitch(name, text, key, onActivated)
			local button = newButton(body, {
				Name = name,
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, ROW),
			})
			newLabel(button, {
				Text = text,
				Font = THEME.FONT_MEDIUM,
				Position = UDim2.fromOffset(12, 0),
				Size = UDim2.new(1, -(LAYOUT.SWITCH_WIDTH + 30), 1, 0),
			})
			local pill = create("Frame", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(LAYOUT.SWITCH_WIDTH, LAYOUT.SWITCH_HEIGHT),
				BorderSizePixel = 0,
			}, button)
			addCorner(pill, UDim.new(1, 0))
			local knob = create("Frame", {
				AnchorPoint = Vector2.new(0, 0.5),
				Size = UDim2.fromOffset(LAYOUT.KNOB_SIZE, LAYOUT.KNOB_SIZE),
				BackgroundColor3 = THEME.KNOB,
				BorderSizePixel = 0,
			}, pill)
			addCorner(knob, UDim.new(1, 0))

			bindView({ key }, function()
				local isOn = State.get(key) == true
				pill.BackgroundColor3 = isOn and THEME.ACCENT or THEME.SWITCH_OFF
				knob.Position = isOn and knobOn or knobOff
			end)
			button.Activated:Connect(onActivated)
		end

		addSection(TEXT.SECTION_CHARACTER)
		addStepper("Velocidade", function()
			return "walkSpeed"
		end, { "walkSpeed" })
		addStepper("Pulo", Stats.activeJumpStat, { "jumpStat", "jumpPower", "jumpHeight" })

		addSection(TEXT.SECTION_CAMERA)
		addStepper("FOV", function()
			return "fieldOfView"
		end, { "fieldOfView" })

		-- Predefinições do CONFIG.PRESETS: uma fileira de botões
		local presets = CONFIG.PRESETS
		if #presets > 0 then
			addSection(TEXT.SECTION_PRESETS)
			local presetRow = create("Frame", {
				Name = "Predefinicoes",
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, ROW),
				BackgroundTransparency = 1,
			}, body)
			local total = #presets
			for index, preset in ipairs(presets) do
				local button = newButton(presetRow, {
					Name = "Predefinicao" .. index,
					Text = preset.label,
					Font = THEME.FONT_MEDIUM,
					TextSize = TEXT_SIZE,
					TextTruncate = Enum.TextTruncate.AtEnd,
					Position = UDim2.new((index - 1) / total, (index - 1) * SMALL_GAP / total, 0, 0),
					Size = UDim2.new(1 / total, -(total - 1) * SMALL_GAP / total, 1, 0),
				})
				button.Activated:Connect(function()
					Stats.applyPreset(preset)
				end)
			end
		end

		-- Só fica ativo se houver algum ajuste para desfazer
		local restore = newButton(body, {
			Name = "Restaurar",
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, ROW),
			Text = TEXT.RESTORE,
			Font = THEME.FONT_MEDIUM,
			TextSize = TEXT_SIZE,
		})
		bindView({ "hasOverrides" }, function()
			setButtonEnabled(restore, State.get("hasOverrides") == true)
		end)
		restore.Activated:Connect(Stats.restoreAll)

		addSection(TEXT.SECTION_NPC)
		addSwitch("SwitchNpc", TEXT.NPC_SWITCH, "npcEnabled", Npcs.toggle)
		addStatus("StatusNpc", { "npcEnabled", "npcScanning", "npcCount", "npcHighlighted" }, function()
			if not State.get("npcEnabled") then
				return TEXT.NPC_OFF
			end
			if State.get("npcScanning") then
				return TEXT.NPC_SCANNING
			end
			return string.format(TEXT.NPC_STATUS, State.get("npcCount") or 0, State.get("npcHighlighted") or 0)
		end)

		-- Lista dos NPCs mais próximos (linhas fixas; as vazias ficam em branco)
		local listLabels = {}
		for index = 1, CONFIG.NPC.LIST_SIZE do
			listLabels[index] = newLabel(body, {
				Name = "ListaNpc" .. index,
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, LAYOUT.STATUS_HEIGHT),
				TextSize = TEXT_SIZE - 2,
			})
		end
		if #listLabels > 0 then
			bindView({ "npcList" }, function()
				local lines = string.split(State.get("npcList") or "", "\n")
				for index, label in ipairs(listLabels) do
					setText(label, lines[index] or "")
				end
			end)
		end

		addSection(TEXT.SECTION_DETECTION)
		addSwitch("SwitchDeteccao", TEXT.DETECTION_SWITCH, "detectionEnabled", Detector.toggle)
		if UserInputService.MouseEnabled then
			-- só faz sentido onde existe mouse
			addSwitch("SwitchMira", TEXT.AIM_SWITCH, "aimMouse", Detector.toggleAim)
		end
		local card = create("Frame", {
			Name = "CartaoAlvo",
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, LAYOUT.CARD_HEIGHT),
			BackgroundColor3 = THEME.SURFACE,
			BorderSizePixel = 0,
		}, body)
		addCorner(card)
		addStroke(card)
		local targetTitle = newLabel(card, {
			Font = THEME.FONT_BOLD,
			Position = UDim2.fromOffset(12, 8),
			Size = UDim2.new(1, -24, 0, 18),
		})
		local targetDetail = newLabel(card, {
			TextSize = TEXT_SIZE - 1,
			TextColor3 = THEME.MUTED,
			Position = UDim2.fromOffset(12, 28),
			Size = UDim2.new(1, -24, 0, 16),
		})
		bindView({ "targetTitle", "targetDetail" }, function()
			setText(targetTitle, State.get("targetTitle") or "")
			setText(targetDetail, State.get("targetDetail") or "")
		end)

		addSection(TEXT.SECTION_PERF)
		addSwitch("SwitchDesempenho", TEXT.PERF_SWITCH, "perfEnabled", Perf.toggle)
		addStatus("StatusDesempenho", { "perfEnabled", "fps", "ping" }, function()
			if not State.get("perfEnabled") then
				return TEXT.PERF_OFF
			end
			local fps = State.get("fps")
			local ping = State.get("ping")
			return string.format(
				TEXT.PERF_STATUS,
				fps and string.format("%.0f", fps) or TEXT.NO_VALUE,
				ping and string.format(TEXT.PING_VALUE, ping) or TEXT.NO_VALUE
			)
		end)
	end

	function Panel.toggleCollapsed()
		State.set("collapsed", not State.get("collapsed"))
	end

	function Panel.build()
		local old = playerGui:FindFirstChild(CONFIG.GUI_NAME)
		if old then
			old:Destroy() -- garante um único painel, mesmo se o script rodar duas vezes
		end

		buildSkeleton()
		buildBody()

		bindView({ "collapsed" }, function()
			local isCollapsed = State.get("collapsed") == true
			body.Visible = not isCollapsed
			setText(collapseButton, isCollapsed and "+" or "-")
			layout()
		end)
		collapseButton.Activated:Connect(Panel.toggleCollapsed)

		cancelSubscription = State.subscribe(function(key)
			if destroyed then
				return
			end
			local renderers = views[key]
			if renderers then
				for _, render in ipairs(renderers) do
					render()
				end
			end
		end)

		-- O layout reage a mudanças de tela, de conteúdo e de tamanho do painel
		container:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
		bodyList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(layout)
		panel:GetPropertyChangedSignal("AbsoluteSize"):Connect(clampPosition)

		gui.Parent = playerGui -- o pai por último
		layout()
	end

	function Panel.destroy()
		destroyed = true
		if cancelSubscription then
			cancelSubscription()
			cancelSubscription = nil
		end
		if gui then
			gui:Destroy()
			gui = nil
		end
	end
end

--------------------------------------------------------------------
-- 10. INICIALIZAÇÃO E ENCERRAMENTO
--------------------------------------------------------------------
local isShutdown = false

local function shutdown()
	if isShutdown then
		return
	end
	isShutdown = true
	Detector.stop()
	Perf.stop()
	Npcs.stop()
	Stats.stop()
	CharacterTracker.stop()
	Panel.destroy()
end

local function initialize()
	Npcs.cleanupStale()

	State.set("collapsed", CONFIG.DEFAULTS.collapsed)
	State.set("aimMouse", CONFIG.DEFAULTS.aimMouse)
	Panel.build()

	-- Assinantes primeiro; depois o rastreador dispara os eventos do personagem
	Stats.start()
	Detector.start()
	Perf.start()
	Npcs.start()
	CharacterTracker.start()

	Detector.setEnabled(CONFIG.DEFAULTS.detectionEnabled)
	Perf.setEnabled(CONFIG.DEFAULTS.perfEnabled)
	Npcs.setEnabled(CONFIG.DEFAULTS.npcEnabled)

	script.Destroying:Connect(shutdown)
	print("[PainelBasico] v" .. CONFIG.VERSION .. " carregado.")
end

initialize()
