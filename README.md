# 🧹 Limpeza do PC

App para Windows que **analisa o computador**, mostra o que é lixo e cache, e deixa você escolher o que limpar.

Cada item aparece numa de quatro cores, conforme o risco de apagar:

| Cor | Significado |
|---|---|
| 🟢 **Verde** | Seguro, pode apagar. Já vem marcado. |
| 🟡 **Amarelo** | Pode apagar, mas depende de como você usa o PC. |
| 🔵 **Azul** | Avalie antes de apagar (cache do Google Drive). |
| 🔴 **Vermelho** | Não mexa. Aparece só como informação e não pode ser marcado. |

> 🔒 **Arquivos da Autodesk nunca são apagados**, mesmo os que estão escondidos dentro de outras pastas (AutoCAD, Revit, 3ds Max, Maya, Fusion 360, ODIS, FLEXnet etc.).

![Janela principal](docs/img/janela-principal.png)

---

## ✅ Requisitos

- Windows 10 ou 11
- PowerShell 5.1, que já vem no Windows. **Não precisa instalar nada.**

---

## 📥 Como baixar

### Opção 1: baixar o ZIP (mais fácil)

1. No topo desta página do GitHub, clique no botão verde **`<> Code`** e depois em **Download ZIP**.
2. **Antes de extrair**, clique com o botão direito no arquivo `.zip` e escolha **Propriedades**. Marque **Desbloquear** e clique em **OK**.
   > Esse passo evita que o Windows bloqueie o app por ter vindo da internet.
3. Clique com o botão direito no `.zip`, escolha **Extrair tudo...** e selecione uma pasta, por exemplo `Documentos\Limpeza`.

### Opção 2: clonar com Git

```powershell
git clone https://github.com/marqmathh/Limpeza_pc.git
```

---

## ▶️ Como executar

Dê **dois cliques** em **`Limpeza do PC.bat`**. A janela abre e a análise começa sozinha.

Também dá para abrir pelo PowerShell, de dentro da pasta do app:

```powershell
powershell -ExecutionPolicy Bypass -File .\LimpezaPC.ps1
```

### Modo administrador (opcional)

Alguns itens do sistema aparecem em **cinza** porque precisam de permissão de administrador. São eles: Temporários do Windows, Cache do Windows Update, Relatórios de erro do sistema e Otimização de Entrega.

Para liberar esses itens, clique em **"Abrir como administrador"** e confirme o aviso do Windows. O app reabre com permissão total.

---

## 🖱️ Como usar

### 1. Espere a análise

Ao abrir, o app mede cada pasta de lixo e cache. Isso pode levar de alguns segundos a alguns minutos. Quando a barra chegar ao fim, aparece **"Análise concluída"**.

Só aparecem os itens que existem no seu PC e que ocupam mais de 1 MB.

### 2. Veja o total de cada lista

O nome de cada lista mostra **quantos itens ela tem** e o **tamanho total**:

![Listas com o total no nome](docs/img/listas-com-total.png)

### 3. Marque o que quer limpar

- **Uma lista inteira:** clique na faixa colorida (**VERDE**, **AMARELO** ou **AZUL**). Isso marca ou desmarca todos os itens daquela cor, e a faixa mostra quanto está marcado.
- **Item por item:** marque a caixinha ao lado de cada item.
- **Atalhos:** o botão **"Marcar recomendados"** volta à seleção padrão (só os verdes), e **"Desmarcar tudo"** limpa a seleção.

![Seleção por cor](docs/img/selecao-por-cor.png)

O total do que está marcado aparece no canto inferior direito, em **"Selecionado: X itens • Y GB"**.

### 4. Veja os detalhes de um item

Clique no **nome** de um item para ver, no painel de baixo:
- o que ele é;
- se é seguro apagar;
- quanto vai ser preservado;
- **quais pastas exatamente** serão limpas.

![Detalhes de um item](docs/img/detalhes-item.png)

### 5. Limpe

1. Clique em **"Limpar selecionados"**.
2. Confira a lista na janela de confirmação e clique em **Sim**.
3. Quando terminar, aparece quanto espaço foi liberado. O painel de baixo mostra o resultado de cada item.
4. O app analisa o PC de novo automaticamente.

> ⚠️ **A limpeza é definitiva.** Os arquivos não vão para a Lixeira.

---

## ⏰ Abertura automática

O app pode abrir sozinho num horário fixo, para você não esquecer de limpar o PC. Ele **só abre e faz a análise**. A limpeza continua sendo você quem decide e confirma.

Clique em **"Abertura automática..."** e escolha:

- **Horário:** a hora em que o app vai abrir.
- **Dias da semana:** marque os dias, por exemplo de segunda a sexta às 13:00. Os atalhos **Segunda a sexta**, **Todos os dias** e **Nenhum** agilizam.
- **A cada X dias:** por exemplo a cada 15 ou 20 dias, a partir da data que você escolher.

Antes de salvar, a janela mostra quando será a **próxima abertura**. Clique em **Salvar**.

![Abertura automática](docs/img/abertura-automatica.png)

Depois de salvar, o topo da janela principal mostra o agendamento e a próxima abertura, por exemplo: *"Abertura automática: segunda a sexta às 13:00 • próxima: sex 12/12 às 13:00"*.

**Como funciona:**
- **PC desligado no horário:** aquela data é **pulada**, e o app abre só na próxima data agendada. Ele não abre atrasado quando você liga o PC.
- **Usuário conectado:** o app só abre se você estiver conectado ao Windows naquele horário.
- **Agendador de Tarefas:** o agendamento é feito pelo Agendador de Tarefas do Windows, com a tarefa **"Limpeza do PC - Abertura automatica"**. Não fica nada rodando em segundo plano e não precisa de administrador.
- **Mudar ou desligar:** abra **"Abertura automática..."** de novo, altere e clique em **Salvar**, ou clique em **Desativar abertura automática**.

> 📁 Se você **mover a pasta do app** para outro lugar, abra o app e salve a abertura automática de novo, para o Windows encontrar o novo caminho.

---

## 📋 O que cada lista contém

### 🟢 Verde: seguro

| Item | O que é |
|---|---|
| Arquivos temporários do usuário | Restos de instaladores e programas (pasta `%TEMP%`) |
| Temporários do Windows* | `C:\Windows\Temp` |
| Cache de shaders da NVIDIA / AMD / DirectX | O driver recria. Os jogos podem engasgar um pouco na primeira vez que abrirem. |
| Atualizações antigas do Adobe | Pacotes `.msp` que já foram instalados |
| Cache de miniaturas | Miniaturas do Explorador de Arquivos |
| Cache do Chrome, Edge, Brave, Opera e Firefox | Não afeta senhas, histórico nem favoritos |
| Cache do VS Code, Discord e loja Steam | Recriado ao abrir os programas |
| Relatórios de erro e crash dumps | Registros de travamentos antigos |
| Cache do Windows Update* e Otimização de Entrega* | Atualizações já baixadas |
| Lixeira | Esvazia a Lixeira |

\* Precisa do modo administrador.

### 🟡 Amarelo: depende do uso

| Item | Quando apagar |
|---|---|
| Cache do npm, Yarn, pip, Gradle e NuGet | Os pacotes são baixados de novo no próximo build |
| Navegadores do Playwright | Se não roda testes automatizados (reinstale com `npx playwright install`) |
| Downloads pendentes do Epic Games | Uma atualização pausada recomeça do zero |
| Emuladores Android (AVD) e Android SDK | Só se você não desenvolve mais para Android |
| Docker | Roda `docker system prune`. Só aparece com o Docker Desktop aberto. |

### 🔵 Azul: avaliar antes

| Item | Cuidado |
|---|---|
| Cache do Google Drive | São cópias de arquivos que já estão na nuvem. Arquivos que **ainda não subiram** podem se perder. Para limpar: confira se o Drive mostra tudo sincronizado, **feche o Drive** (ícone > Sair) e clique em **Analisar novamente**. |

### 🔴 Vermelho: não mexer

| Item | Por quê |
|---|---|
| Programas Autodesk | Protegidos sempre |
| Windows Installer | Apagar quebra desinstalações e atualizações |
| Memória virtual e hibernação | Arquivos do sistema (`pagefile.sys`, `hiberfil.sys`) |
| Componentes do Windows (WinSxS) | Para reduzir com segurança, use como administrador: `Dism /Online /Cleanup-Image /StartComponentCleanup` |

---

## 🛡️ Proteções

- **Autodesk:** nada com nome ligado à Autodesk é apagado. Na pasta Temp, o app procura também dentro das subpastas.
- **Atalhos de pasta (junções):** o app remove só o atalho, nunca a pasta para onde ele aponta.
- **Pastas do sistema:** o app nunca apaga uma pasta inteira como `C:\`, `C:\Windows`, `Program Files` ou a pasta do seu usuário. Ele só limpa o conteúdo das pastas de cache da lista.
- **Arquivos em uso:** são pulados sem erro. O resultado mostra quantos ficaram para trás.

---

## ❓ Dúvidas frequentes

**Alguns itens estão em cinza e não consigo marcar. Por quê?**
Clique no item para ver o motivo. Normalmente é um destes:
- **Requer administrador:** use o botão "Abrir como administrador".
- **Google Drive aberto:** feche o Drive e clique em "Analisar novamente".
- **Docker fechado:** abra o Docker Desktop e clique em "Analisar novamente".

**Limpei, mas alguns arquivos ficaram. Por quê?**
Estavam em uso. Feche o programa correspondente (por exemplo o Chrome ou o Steam) e limpe de novo.

**O Windows bloqueou o app ou mostrou um aviso de segurança.**
Isso acontece com arquivos baixados da internet. Clique com o botão direito em `LimpezaPC.ps1` e `Limpeza do PC.bat`, escolha **Propriedades**, marque **Desbloquear** e clique em **OK**. Também dá para desbloquear pelo PowerShell, de dentro da pasta:

```powershell
Get-ChildItem | Unblock-File
```

**O app não abriu no horário agendado.**
Confira se o PC estava ligado e se você estava conectado ao Windows naquele horário. Se não estava, a data foi pulada de propósito. Para testar, agende para 2 minutos à frente. Também dá para abrir o **Agendador de Tarefas** do Windows, clicar com o botão direito em **"Limpeza do PC - Abertura automatica"** e escolher **Executar**.

**Quero só ver a análise, sem a janela.**

```powershell
powershell -ExecutionPolicy Bypass -File .\LimpezaPC.ps1 -Teste
```

Esse modo só mostra a tabela no console e **não apaga nada**.

---

## 📁 Arquivos do projeto

| Arquivo | Para que serve |
|---|---|
| `Limpeza do PC.bat` | Atalho para abrir o app com dois cliques |
| `LimpezaPC.ps1` | O app (interface e motor de limpeza) |
| `docs/img/` | Imagens deste README |
