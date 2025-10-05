#!/bin/bash
# Script de test rapide pour diagnostiquer les problèmes

echo "🔧 Diagnostic SysMonitor Pro"
echo "==========================="

# Test 1: Vérification de la syntaxe
echo "1️⃣ Test de syntaxe..."
if bash -n main.sh; then
    echo "✅ main.sh - syntaxe OK"
else
    echo "❌ main.sh - erreur de syntaxe"
    exit 1
fi

# Test 2: Test du module logger
echo "2️⃣ Test du module logger..."
if bash -c "source lib/logger.sh 2>/dev/null && echo 'Logger OK'"; then
    echo "✅ Module logger - OK"
else
    echo "❌ Module logger - problème"
    bash -c "source lib/logger.sh" 
fi

# Test 3: Test de chargement des configurations
echo "3️⃣ Test des configurations..."
if bash -c "source config/settings.conf && source config/thresholds.conf && echo 'Config OK'" 2>/dev/null; then
    echo "✅ Configurations - OK"
else
    echo "❌ Configurations - problème"
fi

# Test 4: Test minimal du script principal
echo "4️⃣ Test minimal main.sh..."
export LOG_DIR="/tmp/sysmonitor_diag"
export REPORT_DIR="/tmp/sysmonitor_diag"
mkdir -p "$LOG_DIR" "$REPORT_DIR"

if timeout 10s bash -c "
    cd \$(pwd)
    # Source des configs sans exit
    set +e
    source config/settings.conf 2>/dev/null
    source config/thresholds.conf 2>/dev/null
    set -e
    
    # Test de chargement des modules
    source lib/logger.sh 2>/dev/null
    log_info 'Test diagnostic OK'
    echo 'SUCCESS_MARKER'
" 2>/dev/null | grep -q "SUCCESS_MARKER"; then
    echo "✅ Test minimal - OK"
else
    echo "❌ Test minimal - problème"
fi

# Nettoyage
rm -rf "/tmp/sysmonitor_diag"

echo ""
echo "✨ Diagnostic terminé"