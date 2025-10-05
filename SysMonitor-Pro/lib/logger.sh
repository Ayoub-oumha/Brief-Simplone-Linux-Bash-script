#!/bin/bash
# SysMonitor Pro - Système de logging avancé
# lib/logger.sh

# === CONFIGURATION LOGGING ===
# Variables globales pour le logging
LOG_LEVELS=("DEBUG" "INFO" "WARNING" "ERROR" "CRITICAL")
LOG_COLORS=(
    [DEBUG]="\033[0;36m"      # Cyan
    [INFO]="\033[0;32m"       # Vert
    [WARNING]="\033[0;33m"    # Jaune
    [ERROR]="\033[0;31m"      # Rouge
    [CRITICAL]="\033[1;31m"   # Rouge gras
)
LOG_RESET="\033[0m"

# === FONCTIONS UTILITAIRES ===

# Vérification du niveau de log
is_log_level_enabled() {
    local current_level="$1"
    local configured_level="${LOG_LEVEL:-INFO}"
    
    declare -A levels_priority=([DEBUG]=0 [INFO]=1 [WARNING]=2 [ERROR]=3 [CRITICAL]=4)
    
    [[ ${levels_priority[$current_level]} -ge ${levels_priority[$configured_level]} ]]
}

# Création du répertoire de logs si nécessaire
ensure_log_directory() {
    if [[ ! -d "$LOG_DIR" ]]; then
        mkdir -p "$LOG_DIR" || {
            echo "Erreur: Impossible de créer le répertoire de logs $LOG_DIR" >&2
            return 1
        }
    fi
}

# === FONCTION PRINCIPALE DE LOGGING ===

log_with_level() {
    local level="$1"
    local message="$2"
    local caller_info="${3:-}"
    
    # Vérification du niveau de log
    is_log_level_enabled "$level" || return 0
    
    # Préparation des informations
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local hostname=$(hostname -s)
    local pid=$$
    
    # Ajout d'informations sur l'appelant si fourni
    local caller_str=""
    if [[ -n "$caller_info" ]]; then
        caller_str=" [$caller_info]"
    fi
    
    # Création du répertoire de logs
    ensure_log_directory || return 1
    
    # Format de log: [TIMESTAMP] [HOSTNAME] [PID] [LEVEL] MESSAGE [CALLER]
    local log_entry="[$timestamp] [$hostname] [$pid] [$level]$caller_str $message"
    
    # Affichage console avec couleurs si terminal interactif
    if [[ -t 1 ]]; then
        local color="${LOG_COLORS[$level]:-}"
        echo -e "${color}${log_entry}${LOG_RESET}"
    else
        echo "$log_entry"
    fi
    
    # Écriture dans le fichier de log
    echo "$log_entry" >> "$LOG_FILE" 2>/dev/null || {
        echo "Erreur: Impossible d'écrire dans le fichier de log $LOG_FILE" >&2
        return 1
    }
    
    # Envoi vers syslog pour les niveaux ERROR et CRITICAL
    if [[ "$SYSLOG_ENABLED" == "true" && ("$level" == "ERROR" || "$level" == "CRITICAL") ]]; then
        send_to_syslog "$level" "$message"
    fi
    
    # Rotation automatique des logs si nécessaire
    check_log_rotation
}

# === FONCTIONS DE LOGGING PAR NIVEAU ===

log_debug() {
    local caller="${BASH_SOURCE[1]##*/}:${BASH_LINENO[0]}:${FUNCNAME[1]}"
    log_with_level "DEBUG" "$1" "$caller"
}

log_info() {
    log_with_level "INFO" "$1"
}

log_success() {
    log_with_level "INFO" "✓ $1"
}

log_warning() {
    log_with_level "WARNING" "⚠ $1"
}

log_error() {
    local caller="${BASH_SOURCE[1]##*/}:${BASH_LINENO[0]}:${FUNCNAME[1]}"
    log_with_level "ERROR" "✗ $1" "$caller"
}

log_critical() {
    local caller="${BASH_SOURCE[1]##*/}:${BASH_LINENO[0]}:${FUNCNAME[1]}"
    log_with_level "CRITICAL" "🔥 $1" "$caller"
    
    # Pour les erreurs critiques, on peut également envoyer une notification
    send_critical_notification "$1"
}

# === FONCTIONS SPÉCIALISÉES ===

# Logging avec contexte pour le monitoring
log_metric() {
    local metric_name="$1"
    local metric_value="$2"
    local metric_unit="${3:-}"
    local status="${4:-OK}"
    
    local message="METRIC [$metric_name] = $metric_value"
    [[ -n "$metric_unit" ]] && message+=" $metric_unit"
    message+=" [$status]"
    
    case "$status" in
        "OK"|"NORMAL") log_info "$message" ;;
        "WARNING") log_warning "$message" ;;
        "CRITICAL"|"ERROR") log_error "$message" ;;
        *) log_info "$message" ;;
    esac
}

# Logging pour les performances
log_performance() {
    local operation="$1"
    local duration="$2"
    local unit="${3:-ms}"
    
    log_debug "PERF [$operation] completed in $duration $unit"
}

# === INTÉGRATION SYSLOG ===

send_to_syslog() {
    local level="$1"
    local message="$2"
    
    if command -v logger >/dev/null 2>&1; then
        local syslog_priority
        case "$level" in
            "DEBUG") syslog_priority="${SYSLOG_FACILITY}.debug" ;;
            "INFO") syslog_priority="${SYSLOG_FACILITY}.info" ;;
            "WARNING") syslog_priority="${SYSLOG_FACILITY}.warning" ;;
            "ERROR") syslog_priority="${SYSLOG_FACILITY}.err" ;;
            "CRITICAL") syslog_priority="${SYSLOG_FACILITY}.crit" ;;
            *) syslog_priority="${SYSLOG_FACILITY}.info" ;;
        esac
        
        logger -p "$syslog_priority" -t "SysMonitor" "$message" 2>/dev/null || true
    fi
}

# === ROTATION DES LOGS ===

check_log_rotation() {
    [[ -f "$LOG_FILE" ]] || return 0
    
    local max_size_bytes
    case "${LOG_MAX_SIZE:-10M}" in
        *K|*k) max_size_bytes=$((${LOG_MAX_SIZE%[Kk]} * 1024)) ;;
        *M|*m) max_size_bytes=$((${LOG_MAX_SIZE%[Mm]} * 1024 * 1024)) ;;
        *G|*g) max_size_bytes=$((${LOG_MAX_SIZE%[Gg]} * 1024 * 1024 * 1024)) ;;
        *) max_size_bytes=${LOG_MAX_SIZE:-10485760} ;;
    esac
    
    local current_size=$(stat -f%z "$LOG_FILE" 2>/dev/null || stat -c%s "$LOG_FILE" 2>/dev/null || echo 0)
    
    if [[ $current_size -gt $max_size_bytes ]]; then
        rotate_log_file
    fi
}

rotate_log_file() {
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local rotated_file="${LOG_FILE}.${timestamp}"
    
    if mv "$LOG_FILE" "$rotated_file" 2>/dev/null; then
        log_info "Log file rotated to $(basename "$rotated_file")"
        
        # Compression du fichier rotaté (optionnel)
        if command -v gzip >/dev/null 2>&1; then
            gzip "$rotated_file" &
        fi
        
        # Nettoyage des anciens logs
        cleanup_old_logs
    fi
}

cleanup_old_logs() {
    local retention_days="${LOG_RETENTION_DAYS:-7}"
    
    if [[ "$CLEANUP_ENABLED" == "true" ]]; then
        find "$LOG_DIR" -name "$(basename "$LOG_FILE").*" -type f -mtime "+$retention_days" -delete 2>/dev/null || true
    fi
}

# === NOTIFICATIONS CRITIQUES ===

send_critical_notification() {
    local message="$1"
    
    # Notification par email si configuré
    if [[ "$EMAIL_ALERTS" == "true" && -n "$EMAIL_RECIPIENT" ]]; then
        send_email_alert "CRITICAL" "$message" &
    fi
    
    # Autres types de notifications peuvent être ajoutés ici
    # (Slack, Discord, webhook, etc.)
}

send_email_alert() {
    local level="$1"
    local message="$2"
    local subject="SysMonitor Pro [$level] Alert - $(hostname)"
    
    if command -v mail >/dev/null 2>&1; then
        echo "Alert: $message" | mail -s "$subject" "$EMAIL_RECIPIENT" 2>/dev/null || true
    fi
}

# === INITIALISATION ===

init_logger() {
    # Chargement de la configuration si pas déjà fait
    if [[ -z "${LOG_DIR:-}" ]]; then
        local script_dir="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
        local config_file="$script_dir/../config/settings.conf"
        
        if [[ -f "$config_file" ]]; then
            source "$config_file"
        else
            echo "Warning: Configuration file not found, using defaults" >&2
            LOG_DIR="${script_dir}/../logs"
            LOG_FILE="${LOG_DIR}/sysmonitor.log"
            LOG_LEVEL="INFO"
            SYSLOG_ENABLED="false"
        fi
    fi
    
    # Création du répertoire de logs
    ensure_log_directory
    
    log_debug "Logger initialized with level: $LOG_LEVEL"
}

# Auto-initialisation si le script est sourcé
if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
    init_logger
fi