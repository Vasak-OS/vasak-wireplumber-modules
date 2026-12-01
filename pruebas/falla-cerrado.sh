#!/usr/bin/env bash
#
# Que el gate de la cámara falle cerrado: ningún early-return de error o de
# identidad desconocida en `al_seleccionar_acceso()` sale sin negar antes.
#
# Es una prueba de fuente por lo mismo que las otras de `pruebas/`: la función es
# `static` y depende de `WpEvent`/`WpClient`, que no se pueden instanciar sin un
# servidor de PipeWire.
#
# Qué se rompía: `al_seleccionar_acceso()` es el único lugar que adjunta el
# gestor deny-by-default. Si salía por un `return` sin adjuntarlo, valía el acceso
# por omisión de WirePlumber, que en `pipewire-0-priv` concede la cámara: no
# poder decidir terminaba concediendo (issue #14). `negar_cliente()` adjunta el
# gestor y marca NEGADA, y tiene que estar antes de cada una de esas salidas.
# Los caminos de error pasan por `cerrar_acceso()`, que además defiere a quien ya
# decidió (configuración, portal) y sólo si nadie decidió llama a `negar_cliente()`.
#
# Uso: pruebas/falla-cerrado.sh
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

FUENTE=src/permisos-de-medios/modulo.c
fallos=0
ok()  { printf '  \033[32m✓\033[0m %s\n' "$1"; return 0; }
mal() { printf '  \033[31m✗\033[0m %s\n' "$1"; fallos=$((fallos + 1)); return 0; }

codigo=$(awk -f pruebas/sin-comentarios.awk "$FUENTE")

# Que el filtro no se haya comido el archivo.
if ! grep -q 'al_seleccionar_acceso' <<<"$codigo"; then
    mal "sin-comentarios.awk no devolvió nada de $FUENTE: lo de abajo no miraría nada"
fi

# Cuerpo de la función, cortado en la llave que cierra en la columna cero.
cuerpo=$(awk '
    /^[[:space:]]*al_seleccionar_acceso *\(/ { dentro = 1 }
    dentro { print }
    dentro && $0 == "}" { exit }
' <<<"$codigo")

if [[ -z "$cuerpo" ]]; then
    mal "no se encontró al_seleccionar_acceso() en $FUENTE"
fi

# Desde la línea que abre la condición hasta el primer `return` de esa rama
# (inclusive, y también si es inline como `if (x) return;`): ahí tiene que haber
# una llamada a cerrar_acceso. Se corta en ese `return`, así una llamada
# posterior y ajena no hace pasar la prueba; en esa misma línea sólo cuenta lo que
# está antes del `return` (`if (x) return; cerrar_acceso (...)` es código muerto).
niega_antes_de_salir () {
    awk -v pat="$1" '
        index($0, pat) { dentro = 1 }
        dentro {
            if (match($0, /(^|[^[:alnum:]_])return([^[:alnum:]_]|$)/)) {
                print substr($0, 1, RSTART)
                exit
            }
            print
        }
    ' <<<"$cuerpo" | grep -qE '(^|[^[:alnum:]_])cerrar_acceso \('
}

while IFS='|' read -r pat que; do
    if [[ -z "$(grep -F -- "$pat" <<<"$cuerpo")" ]]; then
        mal "no se encontró la condición «$que» en al_seleccionar_acceso()"
    elif niega_antes_de_salir "$pat"; then
        ok "$que: se cierra el acceso antes de salir"
    else
        mal "$que: sale sin cerrar el acceso y el cliente queda con el acceso por omisión (la cámara abierta)"
    fi
done <<'LISTA'
vasak_medios_inicio_del_proceso (|no se puede fijar la identidad del proceso
props == NULL|el cliente no tiene propiedades
LISTA

printf '\n'
if [[ "$fallos" -eq 0 ]]; then
    printf '\033[32mSin fallos.\033[0m\n'
else
    printf '\033[31m%s fallo(s).\033[0m\n' "$fallos"
fi
exit $(( fallos > 0 ? 1 : 0 ))
