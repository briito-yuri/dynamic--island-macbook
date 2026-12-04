# Dynamic Island Mac

[English](README.md) | **Português** | [Deutsch](README.de.md) | [Français](README.fr.md)

Um painel compacto no topo da tela do Mac para acompanhar sessões ativas de agentes de IA, compartilhar arquivos e acessar controle de áudio, agenda e clima sem trocar de janela. Ele se encaixa ao redor do notch da câmera nos MacBooks compatíveis e fica centralizado no topo em outros Macs.

[Baixar o instalador para macOS](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest)

![Dynamic Island Mac exibindo um projeto em andamento e sua tarefa aninhada](docs/images/liquid-glass-frosted.png)

## Por que eu fiz este projeto

Trabalhar com múltiplos agentes de IA rodando em paralelo (Codex e Antigravity) exigia trocar de janela o tempo todo só para conferir o progresso de uma tarefa, arrastar arquivos do Finder ou baixar o volume de uma aba do navegador. Eu fiz o Dynamic Island Mac para manter esse contexto sempre visível no topo da tela — encaixado no notch do MacBook ou centralizado em outros Macs — permitindo acompanhar agentes, soltar arquivos ou ajustar o áudio sem quebrar o foco.

## Usando a ilha

Passe o ponteiro sobre a ilha para expandi-la. A barra compacta mostra a quantidade de sessões ativas.

- **Agentes** mostra o projeto, a tarefa atual e a atividade recente quando disponível. Subagentes aparecem aninhados abaixo do agente principal. Quando a sessão informa um diretório de trabalho, é possível abri-lo no Finder. O app detecta sessões do Codex e do Antigravity localmente e pode usar rótulos locais do Octo para identificar projetos. A prévia usa sessões de exemplo.
- **Arquivos** aceita itens arrastados do Finder e permite compartilhar via AirDrop, Mail ou o menu de compartilhamento do macOS. Remover um item do painel mantém o arquivo original intacto.
- **Mixer** ajusta o volume por aplicativo e mostra a fonte de áudio ativa, incluindo navegadores reproduzindo vídeo. Apple Music e Spotify também exibem detalhes da faixa e controles de reprodução.
- **Agenda** reúne os eventos de hoje do calendário e os temporizadores de alarme direto no painel.
- **Clima** exibe as condições atuais e a previsão para uma cidade selecionada, com atalho para o app Tempo da Apple.

## Temas

Use o ícone de paleta no painel para alternar entre oito temas.

| Liquid Glass Clear | Liquid Glass Frosted |
| :---: | :---: |
| ![Liquid Glass Clear](docs/images/liquid-glass-clear.png) | ![Liquid Glass Frosted](docs/images/liquid-glass-frosted.png) |
| **Aurora** | **Graphite** |
| ![Aurora](docs/images/aurora.png) | ![Graphite](docs/images/graphite.png) |
| **Ember** | **Tide** |
| ![Ember](docs/images/ember.png) | ![Tide](docs/images/tide.png) |
| **Porcelain** | **Original** |
| ![Porcelain](docs/images/porcelain.png) | ![Original](docs/images/original.png) |

## Decisões técnicas

- **Janelas em AppKit com interface declarativa em SwiftUI:** Janelas `NSPanel` sem bordas (`Sources/Ilha.swift`) se ancoram diretamente às margens seguras e à geometria do notch do `NSScreen` (`auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), hospedando views SwiftUI (`Sources/Panels.swift`, `Sources/Themes.swift`) para os estados compacto e expandido sem roubar foco das aplicações ativas.
- **Descoberta de sessões 100% local:** `Sources/Sessions.swift` lê metadados locais de sessões do Codex e do Antigravity (além de rótulos locais opcionais do Octo) diretamente do disco e monta a hierarquia pai/subagente em memória. Nenhum dado de sessão sai do Mac.
- **Roteamento Core Audio por aplicativo:** `Sources/AudioSupport/Audio.swift` e `Sources/AudioSupport/Mixer.swift` consultam `kAudioHardwarePropertyProcessObjectList`, resolvem o `.app` responsável por processos auxiliares XPC compartilhados e fazem o roteamento PCM por aplicativo de forma nativa, sem drivers de áudio de terceiros.
- **Build universal direto com `swiftc` e empacotamento `.pkg`:** `./build.sh` compila diretamente com `swiftc -O` para `arm64` e `x86_64` (unidos via `lipo` para macOS 15+, com Liquid Glass nativo no macOS 26), e `./package.sh` gera o instalador `.pkg` universal com `productbuild` e o checksum SHA-256 em `dist/`.

## Permissões

A configuração solicita cada permissão na sua conta do macOS. Você pode usar normalmente os recursos que não dependem de acessos que preferir pular.

| Acesso | Usado para |
| --- | --- |
| Áudio do sistema | Controle de volume por aplicativo |
| Calendários | Exibir os eventos de hoje |
| Notificações | Entregar alarmes pelo macOS |
| Localização | Escolher uma cidade próxima para o clima. Também é possível escolher a cidade manualmente |
| Automação | Ler e controlar Apple Music e Spotify. Abra os players que você usa antes de iniciar a configuração |

Os dados de sessão de agentes permanecem no Mac. O painel de clima envia apenas coordenadas aproximadas da cidade selecionada para os provedores meteorológicos.

## Como instalar e compilar

### Instalar pela release

1. Baixe o arquivo `.pkg` na [última release](https://github.com/briito-yuri/dynamic--island-macbook/releases/latest) e abra-o no Instalador do macOS.
2. Após a instalação, abra **Dynamic Island Mac** em Aplicativos.
3. Escolha **Configurar acessos** na primeira abertura para revisar e conceder permissões, ou abra a configuração depois pelo ícone de engrenagem.

O instalador universal funciona em Macs Apple silicon e Intel com macOS 15 ou posterior. Os efeitos nativos de Liquid Glass exigem o macOS 26. O instalador atual não é notarizado. Se o Gatekeeper bloquear o pacote, confirme que ele veio deste repositório e siga as [instruções da Apple para abrir software com segurança](https://support.apple.com/en-us/102445).

### Compilar a partir do código-fonte

Exige as ferramentas de linha de comando do Xcode e o SDK do macOS 26.

```bash
# Compilar para o seu Mac atual
./build.sh

# Gerar o instalador universal (.pkg) e o checksum SHA-256 em dist/
./package.sh
```
