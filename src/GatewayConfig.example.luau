-- Copie este arquivo para GatewayConfig.luau e preencha com os dados do SEU gateway.
-- O GatewayConfig.luau de verdade fica fora do git (esta no .gitignore).
return {
	-- Gateway local (bun run start em gateway/) ou URL publica HTTPS do seu gateway (ex.: Vercel).
	GATEWAY_URL = "http://127.0.0.1:48765",
	-- Se o seu gateway usar a variavel de ambiente GATEWAY_TOKEN, coloque o mesmo valor aqui.
	-- No gateway local sem GATEWAY_TOKEN, deixe vazio.
	GATEWAY_TOKEN = "",
}
