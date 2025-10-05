#!/bin/bash
# Script de test rapide pour Linux
# tests/quick_test.sh

echo "🐧 SysMonitor Pro - Test Rapide Linux"
echo "====================================="

# Vérifications préliminaires
echo "1️⃣ Vérification de l'environnement Linux..."
if [[ "$(uname)" != "Linux" ]]; then
    echo "❌ Ce test nécessite un système Linux"
    echo "💡 Utilisez WSL, une VM Linux, ou un serveur Linux"
    exit 1
fi

echo "✅ Système Linux détecté: $(uname -r)"

# Test de syntaxe rapide
echo "2️⃣ Test de syntaxe des scripts..."
for script in main.sh lib/*.sh; do
    if [[ -f "$script" ]]; then
        if bash -n "$script" 2>/dev/null; then
            echo "✅ $script - syntaxe OK"
        else
            echo "❌ $script - erreur de syntaxe"
            bash -n "$script"
        fi
    fi
done

# Test des commandes requises
echo "3️⃣ Vérification des commandes système..."
commands=("bash" "ps" "free" "df" "uptime" "ping")
for cmd in "${commands[@]}"; do
    if command -v "$cmd" >/dev/null 2>&1; then
        echo "✅ $cmd disponible"
    else
        echo "⚠️  $cmd manquant - certaines fonctions peuvent être limitées"
    fi
done

# Test de permissions
echo "4️⃣ Test des permissions..."
if [[ -x "main.sh" ]]; then
    echo "✅ main.sh exécutable"
else
    echo "🔧 Correction des permissions..."
    chmod +x main.sh lib/*.sh tests/*.sh
    echo "✅ Permissions corrigées"
fi

# Test d'exécution basique
echo "5️⃣ Test d'exécution basique..."
export LOG_DIR="/tmp/sysmonitor_test"
export REPORT_DIR="/tmp/sysmonitor_test"
mkdir -p "$LOG_DIR" "$REPORT_DIR"

if timeout 30s bash -c "
    cd '$(pwd)'
    source lib/logger.sh 2>/dev/null
    log_info 'Test rapide'
    echo 'Logger OK'
" 2>/dev/null; then
    echo "✅ Module logger fonctionnel"
else
    echo "⚠️  Problème avec le module logger"
fi

# Nettoyage
rm -rf "/tmp/sysmonitor_test"

echo ""
echo "🎯 Test rapide terminé!"
echo "📋 Pour un test complet, utilisez: ./tests/functional_test.sh"
echo "🚀 Pour exécuter le monitoring: ./main.sh"