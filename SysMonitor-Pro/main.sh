#!/bin/bash
# SysMonitor Pro - Script principal
# main.sh
# Version: 1.0.0

# === CONFIGURATION STRICTE ===
set -euo pipefail  # Arrêt en cas d'erreur, variables non définies, erreur dans pipes
IFS=$'\n\t'        # Configuration sécurisée du séparateur de champs

# === VARIABLES GLOBALES ===
readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
readonly SCRIPT_VERSION="1.0.0"
readonly START_TIME=$(date +%s.%N)

# Répertoire temporaire pour cette session
TEMP_DIR=""
MONITORING_PID=$$
SESSION_ID="sysmon_$(date +%Y%m%d_%H%M%S)_$$"

# État global du monitoring
declare -A GLOBAL_STATUS
declare -A MODULE_RESULTS
declare -A EXECUTION_TIMES
declare -A ERROR_COUNTS

# === CHARGEMENT DES CONFIGURATIONS ===

load_configuration() {
    local config_dir="$SCRIPT_DIR/config"
    
    # Vérification de l'existence des fichiers de configuration
    local config_files=("settings.conf" "thresholds.conf")
    
    for config_file in "${config_files[@]}"; do
        local config_path="$config_dir/$config_file"
        
        if [[ ! -f "$config_path" ]]; then
            echo "ERREUR: Fichier de configuration manquant: $config_path" >&2
            exit 1
        fi
        
        if [[ ! -r "$config_path" ]]; then
            echo "ERREUR: Impossible de lire le fichier de configuration: $config_path" >&2
            exit 1
        fi
        
        # Chargement sécurisé
        source "$config_path" || {
            echo "ERREUR: Impossible de charger la configuration: $config_path" >&2
            exit 1
        }
    done
    
    # Validation des variables critiques
    validate_configuration
}

validate_configuration() {
    local required_vars=(
        "APP_NAME" "LOG_DIR" "REPORT_DIR" "LIB_DIR"
        "CRITICAL_SERVICES" "CPU_WARNING_THRESHOLD" "MEMORY_WARNING_THRESHOLD"
    )
    
    local missing_vars=()
    
    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            missing_vars+=("$var")
        fi
    done
    
    if [[ ${#missing_vars[@]} -gt 0 ]]; then
        echo "ERREUR: Variables de configuration manquantes: ${missing_vars[*]}" >&2
        exit 1
    fi
    
    # Création des répertoires nécessaires
    for dir in "$LOG_DIR" "$REPORT_DIR"; do
        mkdir -p "$dir" 2>/dev/null || {
            echo "ERREUR: Impossible de créer le répertoire: $dir" >&2
            exit 1
        }
    done
}

# === CHARGEMENT DES MODULES ===

load_modules() {
    local lib_dir="$SCRIPT_DIR/lib"
    local modules=("logger.sh" "system_monitor.sh" "process_manager.sh" "service_checker.sh" "network_utils.sh")
    
    for module in "${modules[@]}"; do
        local module_path="$lib_dir/$module"
        
        if [[ ! -f "$module_path" ]]; then
            echo "ERREUR: Module manquant: $module_path" >&2
            exit 1
        fi
        
        if [[ ! -r "$module_path" ]]; then
            echo "ERREUR: Impossible de lire le module: $module_path" >&2
            exit 1
        fi
        
        # Chargement sécurisé du module
        source "$module_path" || {
            echo "ERREUR: Impossible de charger le module: $module_path" >&2
            exit 1
        }
    done
    
    # Vérification que les fonctions principales sont disponibles
    validate_module_functions
}

validate_module_functions() {
    local required_functions=(
        "log_info" "log_error" "log_success" "log_critical"
        "run_system_monitoring" "run_process_monitoring"
        "run_service_monitoring" "run_network_monitoring"
    )
    
    local missing_functions=()
    
    for func in "${required_functions[@]}"; do
        if ! declare -f "$func" >/dev/null 2>&1; then
            missing_functions+=("$func")
        fi
    done
    
    if [[ ${#missing_functions[@]} -gt 0 ]]; then
        echo "ERREUR: Fonctions manquantes: ${missing_functions[*]}" >&2
        exit 1
    fi
}

# === GESTION D'ERREURS ET SIGNAUX ===

cleanup() {
    local exit_code=$?
    
    log_info "Nettoyage en cours (code de sortie: $exit_code)"
    
    # Nettoyage du répertoire temporaire
    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then
        rm -rf "$TEMP_DIR" 2>/dev/null || true
        log_debug "Répertoire temporaire supprimé: $TEMP_DIR"
    fi
    
    # Arrêt des processus enfants
    local child_pids=$(jobs -p 2>/dev/null || true)
    if [[ -n "$child_pids" ]]; then
        log_debug "Arrêt des processus enfants: $child_pids"
        kill $child_pids 2>/dev/null || true
        sleep 2
        kill -9 $child_pids 2>/dev/null || true
    fi
    
    # Calcul du temps total d'exécution
    local end_time=$(date +%s.%N)
    local total_duration=$(echo "$end_time - $START_TIME" | bc -l 2>/dev/null || echo "0")
    local total_duration_s=${total_duration%.*}
    
    log_info "Session $SESSION_ID terminée après ${total_duration_s}s"
    
    # Résumé final
    if [[ $exit_code -eq 0 ]]; then
        log_success "SysMonitor Pro terminé avec succès"
    else
        log_error "SysMonitor Pro terminé avec des erreurs (code: $exit_code)"
    fi
    
    exit $exit_code
}

# Configuration des gestionnaires de signaux
trap cleanup EXIT
trap 'log_warning "Signal SIGINT reçu, arrêt en cours..."; exit 130' INT
trap 'log_warning "Signal SIGTERM reçu, arrêt en cours..."; exit 143' TERM
trap 'log_error "Signal SIGHUP reçu, redémarrage des logs"; init_logger' HUP

# === FONCTIONS D'ORCHESTRATION ===

initialize_monitoring() {
    log_info "Initialisation de $APP_NAME v$SCRIPT_VERSION"
    log_info "Session ID: $SESSION_ID"
    log_info "PID: $MONITORING_PID"
    log_info "Répertoire de travail: $SCRIPT_DIR"
    
    # Création du répertoire temporaire
    TEMP_DIR=$(mktemp -d -t "sysmonitor.XXXXXX") || {
        log_error "Impossible de créer le répertoire temporaire"
        exit 1
    }
    log_debug "Répertoire temporaire créé: $TEMP_DIR"
    
    # Vérification des prérequis système
    validate_prerequisites
    
    # Initialisation des structures de données
    GLOBAL_STATUS[session_id]="$SESSION_ID"
    GLOBAL_STATUS[start_time]="$(date)"
    GLOBAL_STATUS[script_version]="$SCRIPT_VERSION"
    GLOBAL_STATUS[hostname]="$(hostname)"
    GLOBAL_STATUS[user]="$(whoami)"
    
    log_success "Initialisation terminée avec succès"
}

validate_prerequisites() {
    log_debug "Vérification des prérequis système"
    
    # Commandes système essentielles
    local required_commands=("ps" "grep" "awk" "sed" "sort" "uniq" "wc" "date")
    local missing_commands=()
    
    for cmd in "${required_commands[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_commands+=("$cmd")
        fi
    done
    
    if [[ ${#missing_commands[@]} -gt 0 ]]; then
        log_critical "Commandes système manquantes: ${missing_commands[*]}"
        exit 1
    fi
    
    # Vérification des permissions
    if [[ ! -w "$LOG_DIR" ]]; then
        log_critical "Impossible d'écrire dans le répertoire de logs: $LOG_DIR"
        exit 1
    fi
    
    if [[ ! -w "$REPORT_DIR" ]]; then
        log_critical "Impossible d'écrire dans le répertoire de rapports: $REPORT_DIR"
        exit 1
    fi
    
    # Vérification de l'espace disque
    local available_space=$(df "$LOG_DIR" | tail -1 | awk '{print $4}')
    if [[ $available_space -lt 102400 ]]; then  # 100MB en KB
        log_warning "Espace disque faible dans $LOG_DIR: ${available_space}KB disponible"
    fi
    
    log_debug "Prérequis système validés"
}

# === EXÉCUTION DES MODULES DE MONITORING ===

execute_monitoring_module() {
    local module_name="$1"
    local module_function="$2"
    local module_description="$3"
    
    log_info "Exécution du module: $module_description"
    
    local start_time=$(date +%s.%N)
    local exit_code=0
    local error_message=""
    
    # Exécution du module avec gestion d'erreurs
    if [[ "${ENABLE_PARALLEL_MONITORING:-false}" == "true" ]]; then
        # Exécution en parallèle (mode avancé)
        execute_module_parallel "$module_name" "$module_function"
        exit_code=$?
    else
        # Exécution séquentielle (mode standard)
        execute_module_sequential "$module_name" "$module_function"
        exit_code=$?
    fi
    
    # Calcul du temps d'exécution
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc -l 2>/dev/null || echo "0")
    local duration_ms=$(echo "$duration * 1000" | bc -l 2>/dev/null || echo "0")
    
    # Stockage des résultats
    EXECUTION_TIMES["$module_name"]="${duration_ms%.*}"
    MODULE_RESULTS["$module_name"]="$exit_code"
    
    # Évaluation du résultat
    case $exit_code in
        0)
            log_success "Module $module_name terminé avec succès (${duration_ms%.*}ms)"
            GLOBAL_STATUS["${module_name}_status"]="SUCCESS"
            ;;
        1)
            log_warning "Module $module_name terminé avec des avertissements (${duration_ms%.*}ms)"
            GLOBAL_STATUS["${module_name}_status"]="WARNING"
            ERROR_COUNTS["warnings"]=$((${ERROR_COUNTS["warnings"]:-0} + 1))
            ;;
        *)
            log_error "Module $module_name a échoué avec le code $exit_code (${duration_ms%.*}ms)"
            GLOBAL_STATUS["${module_name}_status"]="ERROR"
            ERROR_COUNTS["errors"]=$((${ERROR_COUNTS["errors"]:-0} + 1))
            ;;
    esac
    
    return $exit_code
}

execute_module_sequential() {
    local module_name="$1"
    local module_function="$2"
    
    # Exécution directe de la fonction
    "$module_function" 2>&1 || return $?
}

execute_module_parallel() {
    local module_name="$1"
    local module_function="$2"
    local max_jobs="${MAX_PARALLEL_JOBS:-4}"
    
    # Vérification du nombre de tâches en cours
    while [[ $(jobs -r | wc -l) -ge $max_jobs ]]; do
        sleep 0.1
    done
    
    # Lancement en arrière-plan
    {
        "$module_function" > "$TEMP_DIR/${module_name}.out" 2> "$TEMP_DIR/${module_name}.err"
        echo $? > "$TEMP_DIR/${module_name}.exit"
    } &
    
    local job_pid=$!
    log_debug "Module $module_name lancé en parallèle (PID: $job_pid)"
    
    # Attente de la fin du module
    wait $job_pid
    
    # Récupération du code de sortie
    local exit_code=0
    if [[ -f "$TEMP_DIR/${module_name}.exit" ]]; then
        exit_code=$(cat "$TEMP_DIR/${module_name}.exit")
    fi
    
    # Traitement de la sortie
    if [[ -f "$TEMP_DIR/${module_name}.out" ]]; then
        cat "$TEMP_DIR/${module_name}.out"
    fi
    
    if [[ -f "$TEMP_DIR/${module_name}.err" ]]; then
        cat "$TEMP_DIR/${module_name}.err" >&2
    fi
    
    return $exit_code
}

# === EXÉCUTION PRINCIPALE ===

run_complete_monitoring() {
    log_info "Début du monitoring système complet"
    
    local overall_status=0
    local modules_executed=0
    local modules_successful=0
    
    # Modules de monitoring à exécuter
    local monitoring_modules=(
        "system:run_system_monitoring:Surveillance système (CPU, mémoire, disque)"
        "process:run_process_monitoring:Gestion des processus"
        "service:run_service_monitoring:Vérification des services"
        "network:run_network_monitoring:Surveillance réseau"
    )
    
    # Exécution de chaque module
    for module_spec in "${monitoring_modules[@]}"; do
        IFS=':' read -r module_name module_function module_description <<< "$module_spec"
        
        ((modules_executed++))
        
        if execute_monitoring_module "$module_name" "$module_function" "$module_description"; then
            ((modules_successful++))
        else
            local module_exit_code=${MODULE_RESULTS["$module_name"]}
            if [[ $module_exit_code -gt $overall_status ]]; then
                overall_status=$module_exit_code
            fi
        fi
        
        # Pause entre les modules si configurée
        local module_interval="${MONITORING_INTERVAL:-0}"
        if [[ $module_interval -gt 0 && $modules_executed -lt ${#monitoring_modules[@]} ]]; then
            log_debug "Pause de ${module_interval}s entre modules"
            sleep "$module_interval"
        fi
    done
    
    # Résumé de l'exécution
    GLOBAL_STATUS[modules_executed]="$modules_executed"
    GLOBAL_STATUS[modules_successful]="$modules_successful"
    GLOBAL_STATUS[modules_failed]="$((modules_executed - modules_successful))"
    GLOBAL_STATUS[overall_status]="$overall_status"
    
    log_info "Monitoring terminé: $modules_successful/$modules_executed modules réussis"
    
    return $overall_status
}

# === GÉNÉRATION DE RAPPORT ===

generate_system_report() {
    if [[ "${REPORT_GENERATION:-true}" != "true" ]]; then
        log_debug "Génération de rapport désactivée"
        return 0
    fi
    
    log_info "Génération du rapport système"
    
    local report_timestamp=$(date +%Y%m%d_%H%M%S)
    local report_file="$REPORT_DIR/system_report_${report_timestamp}.html"
    
    # Génération du rapport HTML
    create_html_report "$report_file"
    
    if [[ -f "$report_file" ]]; then
        log_success "Rapport généré: $report_file"
        GLOBAL_STATUS[report_file]="$report_file"
        
        # Affichage de la taille du rapport
        local report_size=$(stat -f%z "$report_file" 2>/dev/null || stat -c%s "$report_file" 2>/dev/null || echo "0")
        local report_size_human=$(bytes_to_human "$report_size")
        log_debug "Taille du rapport: $report_size_human"
        
        return 0
    else
        log_error "Échec de la génération du rapport"
        return 1
    fi
}

create_html_report() {
    local report_file="$1"
    
    # Début du fichier HTML
    cat > "$report_file" << 'EOF'
<!DOCTYPE html>
<html lang="fr">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>SysMonitor Pro - Rapport Système</title>
    <style>
        body { font-family: 'Segoe UI', Tahoma, Geneva, Verdana, sans-serif; margin: 0; padding: 20px; background: #f5f5f5; }
        .container { max-width: 1200px; margin: 0 auto; background: white; border-radius: 10px; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #2c3e50, #3498db); color: white; padding: 30px; border-radius: 10px 10px 0 0; }
        .header h1 { margin: 0; font-size: 2.5em; font-weight: 300; }
        .header p { margin: 10px 0 0 0; opacity: 0.9; }
        .stats-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(250px, 1fr)); gap: 20px; padding: 30px; }
        .stat-card { background: white; border-radius: 8px; padding: 20px; box-shadow: 0 2px 4px rgba(0,0,0,0.1); }
        .stat-card h3 { margin: 0 0 15px 0; color: #2c3e50; font-size: 1.2em; }
        .metric { display: flex; justify-content: space-between; margin: 10px 0; padding: 8px 0; border-bottom: 1px solid #eee; }
        .metric:last-child { border-bottom: none; }
        .metric-name { font-weight: 500; color: #555; }
        .metric-value { font-weight: bold; }
        .status-ok { color: #27ae60; }
        .status-warning { color: #f39c12; }
        .status-error { color: #e74c3c; }
        .section { margin: 20px 30px; }
        .section h2 { color: #2c3e50; border-bottom: 2px solid #3498db; padding-bottom: 10px; }
        .alert { padding: 15px; margin: 10px 0; border-radius: 5px; }
        .alert-info { background: #d4edda; border: 1px solid #c3e6cb; color: #155724; }
        .alert-warning { background: #fff3cd; border: 1px solid #ffeaa7; color: #856404; }
        .alert-error { background: #f8d7da; border: 1px solid #f5c6cb; color: #721c24; }
        .footer { text-align: center; padding: 20px; color: #666; border-top: 1px solid #eee; }
        .timestamp { font-family: monospace; background: #f8f9fa; padding: 2px 6px; border-radius: 3px; }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <h1>🖥️ SysMonitor Pro</h1>
            <p>Rapport de surveillance système complet</p>
            <p>Généré le: <span class="timestamp">$(date)</span></p>
            <p>Serveur: <strong>$(hostname)</strong> | Session: <strong>$SESSION_ID</strong></p>
        </div>
EOF

    # Ajout des sections de monitoring
    add_summary_section >> "$report_file"
    add_system_metrics_section >> "$report_file"
    add_process_analysis_section >> "$report_file"
    add_service_status_section >> "$report_file"
    add_network_analysis_section >> "$report_file"
    add_alerts_section >> "$report_file"
    
    # Fin du fichier HTML
    cat >> "$report_file" << 'EOF'
        <div class="footer">
            <p>Généré par SysMonitor Pro v$(echo $SCRIPT_VERSION) - $(date)</p>
            <p>Temps total d'exécution: $(calculate_total_execution_time)ms</p>
        </div>
    </div>
</body>
</html>
EOF
}

add_summary_section() {
    cat << EOF
        <div class="stats-grid">
            <div class="stat-card">
                <h3>📊 Résumé Global</h3>
                <div class="metric">
                    <span class="metric-name">Modules exécutés</span>
                    <span class="metric-value">${GLOBAL_STATUS[modules_executed]:-0}</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Modules réussis</span>
                    <span class="metric-value status-ok">${GLOBAL_STATUS[modules_successful]:-0}</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Modules en erreur</span>
                    <span class="metric-value status-error">${GLOBAL_STATUS[modules_failed]:-0}</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Statut global</span>
                    <span class="metric-value $(get_status_class ${GLOBAL_STATUS[overall_status]:-0})">$(get_status_text ${GLOBAL_STATUS[overall_status]:-0})</span>
                </div>
            </div>
            
            <div class="stat-card">
                <h3>⏱️ Performance</h3>
                <div class="metric">
                    <span class="metric-name">Temps système</span>
                    <span class="metric-value">${EXECUTION_TIMES[system]:-0}ms</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Temps processus</span>
                    <span class="metric-value">${EXECUTION_TIMES[process]:-0}ms</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Temps services</span>
                    <span class="metric-value">${EXECUTION_TIMES[service]:-0}ms</span>
                </div>
                <div class="metric">
                    <span class="metric-name">Temps réseau</span>
                    <span class="metric-value">${EXECUTION_TIMES[network]:-0}ms</span>
                </div>
            </div>
        </div>
EOF
}

add_system_metrics_section() {
    echo '        <div class="section">'
    echo '            <h2>🖥️ Métriques Système</h2>'
    
    # Cette section sera remplie avec les données réelles des modules
    # Pour l'instant, on ajoute un placeholder
    cat << 'EOF'
            <div class="alert alert-info">
                Les métriques détaillées du système sont collectées par le module system_monitor.sh
            </div>
EOF
    
    echo '        </div>'
}

add_process_analysis_section() {
    echo '        <div class="section">'
    echo '            <h2>⚙️ Analyse des Processus</h2>'
    echo '            <div class="alert alert-info">'
    echo '                Les données des processus sont analysées par le module process_manager.sh'
    echo '            </div>'
    echo '        </div>'
}

add_service_status_section() {
    echo '        <div class="section">'
    echo '            <h2>🔧 État des Services</h2>'
    echo '            <div class="alert alert-info">'
    echo '                Le statut des services est vérifié par le module service_checker.sh'
    echo '            </div>'
    echo '        </div>'
}

add_network_analysis_section() {
    echo '        <div class="section">'
    echo '            <h2>🌐 Analyse Réseau</h2>'
    echo '            <div class="alert alert-info">'
    echo '                Les données réseau sont collectées par le module network_utils.sh'
    echo '            </div>'
    echo '        </div>'
}

add_alerts_section() {
    echo '        <div class="section">'
    echo '            <h2>⚠️ Alertes et Avertissements</h2>'
    
    local total_errors=${ERROR_COUNTS[errors]:-0}
    local total_warnings=${ERROR_COUNTS[warnings]:-0}
    
    if [[ $total_errors -gt 0 ]] || [[ $total_warnings -gt 0 ]]; then
        if [[ $total_errors -gt 0 ]]; then
            echo "            <div class=\"alert alert-error\">"
            echo "                🔴 $total_errors erreur(s) détectée(s) lors du monitoring"
            echo "            </div>"
        fi
        
        if [[ $total_warnings -gt 0 ]]; then
            echo "            <div class=\"alert alert-warning\">"
            echo "                🟡 $total_warnings avertissement(s) émis lors du monitoring"
            echo "            </div>"
        fi
    else
        echo '            <div class="alert alert-info">'
        echo '                ✅ Aucune alerte détectée - Système en bon état'
        echo '            </div>'
    fi
    
    echo '        </div>'
}

# === FONCTIONS UTILITAIRES ===

get_status_class() {
    local status="$1"
    case $status in
        0) echo "status-ok" ;;
        1) echo "status-warning" ;;
        *) echo "status-error" ;;
    esac
}

get_status_text() {
    local status="$1"
    case $status in
        0) echo "OK" ;;
        1) echo "AVERTISSEMENT" ;;
        *) echo "ERREUR" ;;
    esac
}

calculate_total_execution_time() {
    local total=0
    for time in "${EXECUTION_TIMES[@]}"; do
        total=$((total + time))
    done
    echo "$total"
}

bytes_to_human() {
    local bytes="$1"
    local units=("B" "KB" "MB" "GB" "TB")
    local unit=0
    
    while [[ $bytes -ge 1024 && $unit -lt ${#units[@]} ]]; do
        bytes=$((bytes / 1024))
        ((unit++))
    done
    
    echo "${bytes}${units[$unit]}"
}

# === FONCTION PRINCIPALE ===

main() {
    local args=("$@")
    
    # Chargement de la configuration
    load_configuration
    
    # Chargement des modules
    load_modules
    
    # Initialisation
    initialize_monitoring
    
    log_info "Démarrage de SysMonitor Pro v$SCRIPT_VERSION"
    log_info "Arguments: ${args[*]:-aucun}"
    
    # Exécution du monitoring complet
    local monitoring_status=0
    
    run_complete_monitoring || monitoring_status=$?
    
    # Génération du rapport
    generate_system_report || log_warning "Échec de la génération du rapport"
    
    # Calcul du temps total d'exécution
    local end_time=$(date +%s.%N)
    local total_duration=$(echo "$end_time - $START_TIME" | bc -l 2>/dev/null || echo "0")
    local total_duration_s=${total_duration%.*}
    
    GLOBAL_STATUS[end_time]="$(date)"
    GLOBAL_STATUS[total_duration_s]="$total_duration_s"
    
    # Résumé final
    log_info "=== RÉSUMÉ DE SESSION ==="
    log_info "Session ID: $SESSION_ID"
    log_info "Durée totale: ${total_duration_s}s"
    log_info "Modules exécutés: ${GLOBAL_STATUS[modules_executed]:-0}"
    log_info "Modules réussis: ${GLOBAL_STATUS[modules_successful]:-0}"
    log_info "Erreurs: ${ERROR_COUNTS[errors]:-0}"
    log_info "Avertissements: ${ERROR_COUNTS[warnings]:-0}"
    log_info "Rapport: ${GLOBAL_STATUS[report_file]:-non généré}"
    
    case $monitoring_status in
        0)
            log_success "Monitoring terminé avec succès - Aucun problème détecté"
            ;;
        1)
            log_warning "Monitoring terminé avec des avertissements"
            ;;
        *)
            log_error "Monitoring terminé avec des erreurs critiques"
            ;;
    esac
    
    return $monitoring_status
}

# === POINT D'ENTRÉE ===

# Vérification que le script n'est pas sourcé
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
else
    echo "Ce script doit être exécuté directement, pas sourcé" >&2
    return 1 2>/dev/null || exit 1
fi