import { AdaptadorAutenticacionJwtLocal } from "./adapters/local/local-jwt-auth-adapter.js";
import { AdaptadorAutenticacionCognito } from "./adapters/aws/cognito-auth-adapter.js";
import { crearAsignadorDeGrupos } from "./adapters/aws/cognito-groups-adapter.js";
import { AdaptadorOcrSimulado } from "./adapters/local/stub-ocr-adapter.js";
import { AdaptadorLecturaPublicaDynamoDb } from "./adapters/aws/dynamodb-public-read-adapter.js";
import { AdaptadorProyeccionDynamoDb } from "./adapters/aws/dynamodb-projection-adapter.js";
import { AdaptadorNotificacionSes } from "./adapters/aws/ses-notify-adapter.js";
import { AdaptadorAlmacenamientoS3 } from "./adapters/aws/s3-storage-adapter.js";
import { AdaptadorColaSqs } from "./adapters/aws/sqs-queue-adapter.js";
import { AdaptadorNotificacionCola } from "./adapters/aws/queue-notify-adapter.js";
import { config } from "./config.js";
import { TEMA_CORREO } from "./domain/temas-cola.js";
import { buscarCuentaPorSub } from "./use-cases/accounts/cognito-accounts.js";
/**
 * Ensamblado AWS: se carga solo cuando `PROVEEDOR=aws`, así el modo local no
 * arrastra el SDK. Los valores obligatorios ya los validó `config.js`.
 *
 * Quedan locales a propósito, hasta su propio paso:
 *   - `autenticacion`: JWT firmado con `JWT_SECRET` mientras `PROVEEDOR_AUTENTICACION=local`. Con
 *     `cognito` se verifican los tokens del user pool, la web inicia sesión contra él (`GET /config`) y la API
 *     asigna el grupo del rol al vincular la cuenta (docs/adr/0003-autenticacion-con-cognito.md).
 *   - `ocr`: simulado en la API, que nunca lo llama. Con `OCR_ENABLED=true` la API encola y la Lambda
 *     `ocr` usa Textract; el OCR es del segundo incremento y está apagado por defecto.
 *
 * La API solo pide el proyector (`projector`); lo consume la Lambda `proyector`. El correo sale
 * por SES: directo desde la API o, con `CORREO_CANAL=cola`, a través del notificador.
 */
function construirAutenticacion() {
    const local = new AdaptadorAutenticacionJwtLocal();
    if (config.PROVEEDOR_AUTENTICACION !== "cognito") {
        return local;
    }
    // El acceso del veterinario a una mascota (RN 10) lo sigue firmando la API.
    return new AdaptadorAutenticacionCognito({
        emisor: config.COGNITO_EMISOR,
        idCliente: config.COGNITO_CLIENTE,
        idGrupoUsuarios: config.COGNITO_GRUPO,
        agregarAGrupo: crearAsignadorDeGrupos({ idGrupoUsuarios: config.COGNITO_GRUPO }),
        buscarCuenta: buscarCuentaPorSub,
        accesoVeterinario: local,
    });
}
export function construirPuertosAws() {
    const almacenamiento = new AdaptadorAlmacenamientoS3({ bucket: config.BUCKET_EVIDENCIAS });
    const cola = new AdaptadorColaSqs({
        urls: { normalizer: config.URL_COLA_NORMALIZACION, projector: config.URL_COLA_PROYECCION, [TEMA_CORREO]: config.URL_COLA_CORREO, "bulk-pet-upload": config.URL_COLA_CARGA_MASIVA, ocr: config.URL_COLA_OCR },
        // Con el OCR apagado no hay quien consuma el tema: se descarta en lugar de fallar.
        temasOmitidos: config.OCR_ENABLED ? [] : ["ocr"],
    });
    return {
        almacenamiento,
        ocr: new AdaptadorOcrSimulado(),
        cola,
        autenticacion: construirAutenticacion(),
        notificacion: config.CORREO_CANAL === "cola"
            ? new AdaptadorNotificacionCola({ cola })
            : new AdaptadorNotificacionSes({ remitente: config.CORREO_REMITENTE }),
        lecturaPublica: new AdaptadorLecturaPublicaDynamoDb({ tabla: config.TABLA_PERFIL_PUBLICO, almacenamiento }),
        proyeccion: new AdaptadorProyeccionDynamoDb({ tabla: config.TABLA_PERFIL_PUBLICO }),
    };
}
