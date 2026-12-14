// Ouvre un terminal « Demo-ng » dès que le workbench est prêt.
//
// Le shell qui démarre sourcera ~/.bashrc, où init.sh a ajouté l'affichage
// automatique du menu (menu.sh) : l'extension n'a donc qu'à créer et
// afficher le terminal — le menu s'affiche tout seul derrière.

const vscode = require('vscode');

const TERMINAL_NAME = 'Demo-ng';

function openTerminal() {
    // Évite les doublons si un terminal du même nom existe déjà
    // (session restaurée, deuxième fenêtre, …).
    const existing = vscode.window.terminals.find((t) => t.name === TERMINAL_NAME);
    if (existing) {
        existing.show(true);
        return;
    }
    const terminal = vscode.window.createTerminal({ name: TERMINAL_NAME });
    terminal.show(true);
}

function activate(context) {
    // Petit délai pour laisser le workbench finir son initialisation.
    const timer = setTimeout(openTerminal, 1500);
    context.subscriptions.push({ dispose: () => clearTimeout(timer) });
}

function deactivate() {}

module.exports = { activate, deactivate };