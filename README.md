# JC TECH WinUtil

Programa gratuito estilo WinUtil (Chris Titus Tech Windows Utility), com as
otimizações da ISO JC TECH OS (Windows 11 Pro 25H2, linha estável).

**100% grátis. Sem cobrança, sem cadastro, sem chave.**

Código original JC TECH — inspirado no *formato* do WinUtil (abas Instalar,
Tweaks, Config e Updates), não é uma cópia do código do Chris Titus Tech
(WinUtil é MIT, mas este programa foi escrito do zero com os tweaks da ISO
do Juan).

## Arquivo

- `JC-TECH-WinUtil.ps1` — programa completo (PowerShell 5.1+, WinForms)

## Como rodar

1. Copie o arquivo para o PC com Windows 11.
2. Clique com o botão direito no arquivo → **Executar com o PowerShell**,
   ou abra o **PowerShell como Administrador** e rode:

   ```powershell
   Set-ExecutionPolicy Bypass -Scope Process -Force
   .\JC-TECH-WinUtil.ps1
   ```

3. O programa exige Administrador (`#Requires -RunAsAdministrator`).
4. Salve seu trabalho antes: alguns ajustes só valem depois de reiniciar.
5. **Teste primeiro numa VM** (o programa não foi testado num Windows real
   pelo Muse — só revisão por inspeção; ver "O que não foi testado").

## O que tem em cada aba

### Instalar (via winget)
Chrome, Firefox, Brave, Discord, Steam, Epic Games, OBS Studio, VLC,
7-Zip, Notepad++, Spotify, CPU-Z, HWiNFO e Visual C++ / Build Tools.
Marque os programas e clique em **Instalar selecionados**. Se o `winget`
não existir, instale o App Installer pela Microsoft Store.

### Tweaks (18 ajustes da ISO, com checkbox e reversão)
- Plano de energia JC TECH (duplica o Alto Desempenho e renomeia)
- Modo de Jogo ativado
- Game DVR e gravação da Game Bar desligados
- Telemetria e privacidade fechadas
- Mouse sem aceleração (sem precisão de ponteiro)
- Teclado rápido + sem janela do Shift 5x
- Apps em segundo plano desligados
- Widgets e Notícias desligados
- Notificações desligadas
- Efeitos visuais em desempenho
- Prioridade para jogos (MMCSS — SystemResponsiveness 10, o mínimo que vale)
- Sem limitação de energia + sem hibernação
- Busca sem web (sem Bing)
- Serviços inúteis para manual (SysMain, Fax, Mapas, Xbox, etc.)
- Explorer limpo + resposta rápida
- Modo escuro (opcional, desmarcado)
- HAGS — opcional, desmarcado, com aviso (pode ajudar ou atrapalhar
  conforme placa/driver; exige reiniciar)
- Timer sem HPET (bcdedit) — opcional, desmarcado, precisa reiniciar

Cada tweak mostra o que faz ao ser selecionado, aplica um por um com
`[OK]` / `[X]` / `[?]` no log, e gera um relatório na Área de Trabalho
(`JC-TECH-WinUtil-Relatorio-*.txt`) separando aplicados, pulados e falhas.

### Config
- **Diagnóstico do PC** — somente leitura: Windows/build, CPU, GPU, RAM,
  processos, disco C: livre, MSI Mode (só informado: o Juan ativa via
  GoInterrupt, não é mexido aqui).
- **Backup registro + BCD** — exporta HKCU, HKLM\SOFTWARE e o BCD para
  `C:\ProgramData\JCTech\WinUtil\Backup-<data>`.
- **Desfazer / Restaurar** — antes de aplicar, o programa salva o estado
  original de cada valor de registro, serviço e plano de energia em
  `C:\ProgramData\JCTech\WinUtil\tweak-state.json` e o Desfazer restaura
  exatamente esses valores.

### Updates
- Padrão do Windows (baixa e instala normalmente)
- Recomendado JC TECH (avisa antes de baixar)
- Pausar por 7 dias

O Windows Update **nunca é desligado** por este programa.

## O que ficou de fora de propósito — e por quê

| Fora | Motivo |
|---|---|
| UAC sem prompt | Segurança: elevação sem aviso é risco (achado da análise da ISO) |
| Blocklist de drivers vulneráveis desligada | Segurança: protege contra drivers vulneráveis |
| HVCI / Integridade de Memória (VBS) desligada | Quebra anti-cheat (FACEIT) e o VBS da ISO |
| Defender, Windows Update ou Store desligados | Linha estável do Juan: o essencial continua funcionando |
| Apagar `Windows.old` | Destrutivo e sem volta |
| Apagar as chaves `Run` inteiras | Apaga entradas legítimas junto; a correção da ISO já trata isso |
| `LowRiskFileTypes` com `.exe/.cmd/.reg` | Tira a confirmação de execução de arquivos — risco |
| MSI Mode da GPU | O Juan já ativa via GoInterrupt; aqui só é informado no diagnóstico |
| Desligar o Hypervisor | Contradiz o VBS ligado na ISO |

## O que não foi testado

- **Não foi executado num Windows real.** Não há PowerShell neste ambiente
  Linux, então não foi possível rodar `PSScriptAnalyzer` nem o script.
- Verificação feita: arquivo em ASCII puro, chaves/parênteses/colchetes
  balanceados, revisão por inspeção de cada função (registro, serviços,
  powercfg, bcdedit, winget, WinForms).
- O primeiro teste deve ser numa VM com a ISO JC TECH OS, item por item,
  conferindo o relatório e o Desfazer antes de usar no PC principal.

## Origem dos ajustes

- `JC_TECH_Ajustes.reg` e `JC_TECH_Ajustes_Usuario.reg` da ISO
- `powerplan.ps1` da ISO (plano JC TECH, híbrido/não-híbrido)
- `Otimizar JC TECH OS.cmd` corrigido da ISO 25H2 v2
- Arquivos `.reg` de teclado/mouse enviados pelo Juan em 17/12/2026
