import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Properties;
import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

public class EnviadorRestConsolidados {

    private static SSLContext sslContextPermisivo;
    private static final HostnameVerifier HOSTNAME_VERIFIER_PERMISIVO = (hostname, session) -> true;

    static class RestConfig {
        final String endpoint;
        final int connectTimeout;
        final int readTimeout;
        final boolean ignorarSsl;
        final String authHeader;
        final String apiKeyName;
        final String apiKeyValue;
        final int flushCada;

        RestConfig(Properties p) {
            this.endpoint = p.getProperty("rest.endpoint", "").trim();
            this.connectTimeout = Integer.parseInt(p.getProperty("rest.connect.timeout.ms", "10000").trim());
            this.readTimeout = Integer.parseInt(p.getProperty("rest.read.timeout.ms", "30000").trim());
            this.ignorarSsl = Boolean.parseBoolean(p.getProperty("rest.ssl.ignorar", "true").trim());
            this.authHeader = p.getProperty("rest.header.authorization", "").trim();
            this.apiKeyName = p.getProperty("rest.header.apikey.name", "").trim();
            this.apiKeyValue = p.getProperty("rest.header.apikey.value", "").trim();
            this.flushCada = Math.max(1, Integer.parseInt(p.getProperty("flush.cada", "25").trim()));
        }
    }

    static class RespuestaHttp {
        final int codigo;
        final String cuerpo;

        RespuestaHttp(int codigo, String cuerpo) {
            this.codigo = codigo;
            this.cuerpo = cuerpo;
        }
    }

    public static void main(String[] args) {
        String rutaConfig = (args.length > 0) ? args[0] : "rest_config.properties";

        Properties props = new Properties();
        try (InputStream in = new FileInputStream(rutaConfig)) {
            props.load(in);
        } catch (IOException e) {
            System.err.println("ERROR: No se pudo leer el archivo de configuración: " + rutaConfig);
            return;
        }

        RestConfig cfg = new RestConfig(props);
        if (cfg.endpoint.isEmpty()) {
            System.err.println("ERROR: La propiedad 'rest.endpoint' es obligatoria.");
            return;
        }

        if (cfg.ignorarSsl) {
            configurarSslPermisivo();
        }

        File carpetaSalida = new File(props.getProperty("carpeta.salida", "./salida_rest").trim());
        if (!carpetaSalida.exists() && !carpetaSalida.mkdirs()) {
            System.err.println("ERROR: No se pudo crear la carpeta de salida: " + carpetaSalida.getAbsolutePath());
            return;
        }

        List<String> entradas = Arrays.asList(
                props.getProperty("entrada.fisicos", "").trim(),
                props.getProperty("entrada.empaquetados", "").trim(),
                props.getProperty("entrada.virtuales", "").trim()
        );

        System.out.println("Endpoint destino : " + cfg.endpoint);
        System.out.println("Ignorar SSL/HTTPS: " + cfg.ignorarSsl);

        for (String rutaCsv : entradas) {
            if (rutaCsv.isEmpty()) {
                continue;
            }
            File archivoEntrada = new File(rutaCsv);
            if (!archivoEntrada.exists() || !archivoEntrada.isFile()) {
                System.err.println("[AVISO] Archivo no encontrado, se omite: " + archivoEntrada.getAbsolutePath());
                continue;
            }
            procesarCsvConsolidado(archivoEntrada, carpetaSalida, cfg);
        }

        System.out.println("\nProceso de envío REST finalizado.");
    }

    private static void procesarCsvConsolidado(File archivoCsv, File carpetaSalida, RestConfig cfg) {
        String nombreBase = quitarExtension(archivoCsv.getName());
        File archivoRespuesta = new File(carpetaSalida, nombreBase + "_respuestas_rest.csv");

        System.out.println("\n==================================================");
        System.out.println("Procesando archivo: " + archivoCsv.getName());
        System.out.println("Salida respuestas : " + archivoRespuesta.getAbsolutePath());

        int totalProcesados = 0;
        int totalOk = 0;
        int totalError = 0;
        int totalOmitidos = 0;

        try (BufferedReader br = new BufferedReader(
                new InputStreamReader(new FileInputStream(archivoCsv), StandardCharsets.UTF_8));
             BufferedWriter bw = new BufferedWriter(
                new OutputStreamWriter(new FileOutputStream(archivoRespuesta), StandardCharsets.UTF_8))) {

            String lineaHeader = br.readLine();
            if (lineaHeader == null || lineaHeader.trim().isEmpty()) {
                System.err.println("  [AVISO] Archivo vacío: " + archivoCsv.getName());
                return;
            }

            List<String> headers = parsearLineaCsv(lineaHeader);
            int idxContrato = 1; // Columna B (índice 1 en base 0)
            int idxJson = localizarColumnaJson(headers);

            if (idxJson < 0) {
                System.err.println("  [ERROR] No se encontró columna REQUEST_XFILE_* en " + archivoCsv.getName());
                return;
            }

            // CONTRATO primero, seguido de trazabilidad y respuesta del servicio
            bw.write("CONTRATO,ORIGEN_BD,HTTP_STATUS,RESPUESTA_SERVICIO");
            bw.newLine();

            String linea;
            while ((linea = br.readLine()) != null) {
                if (linea.trim().isEmpty()) {
                    continue;
                }

                List<String> campos = parsearLineaCsv(linea);
                if (campos.size() <= Math.max(idxContrato, idxJson)) {
                    System.err.println("  [AVISO] Fila incompleta omitida después de " + totalProcesados + " registros.");
                    continue;
                }

                String origenBd = campos.get(0).trim();
                String contrato = campos.get(idxContrato).trim();
                String jsonPayload = campos.get(idxJson).trim();

                // Omitir envío y omitir registro en la salida si CTEN_DCTO_IDUNICO es "x"
                if (tieneFolioX(jsonPayload)) {
                    totalOmitidos++;
                    continue;
                }

                RespuestaHttp resp = enviarPostJson(cfg, jsonPayload);
                totalProcesados++;

                if (resp.codigo >= 200 && resp.codigo < 300) {
                    totalOk++;
                } else {
                    totalError++;
                }

                String salidaCsv = String.join(",",
                        escaparCsv(contrato),
                        escaparCsv(origenBd),
                        escaparCsv(String.valueOf(resp.codigo)),
                        escaparCsv(resp.cuerpo)
                );

                bw.write(salidaCsv);
                bw.newLine();

                if (totalProcesados % cfg.flushCada == 0) {
                    bw.flush();
                }
                if (totalProcesados % 100 == 0) {
                    System.out.printf("  [%s] Enviados: %d (OK: %d | Error: %d | Omitidos: %d)%n",
                            archivoCsv.getName(), totalProcesados, totalOk, totalError, totalOmitidos);
                }
            }

            bw.flush();
            System.out.printf("  -> Finalizado [%s]: Enviados=%d | HTTP 2xx=%d | Errores=%d | Omitidos=%d%n",
                    archivoCsv.getName(), totalProcesados, totalOk, totalError, totalOmitidos);

        } catch (IOException e) {
            System.err.println("  [ERROR] Fallo leyendo/escribiendo archivo " + archivoCsv.getName() + ": " + e.getMessage());
            e.printStackTrace();
        }
    }

    private static boolean tieneFolioX(String jsonPayload) {
        if (jsonPayload == null || jsonPayload.isEmpty()) {
            return false;
        }
        return jsonPayload.matches("(?s).*\"CTEN_DCTO_IDUNICO\"\\s*:\\s*\"x\".*")
                || jsonPayload.contains("\"\"CTEN_DCTO_IDUNICO\"\": \"\"x\"\"");
    }

    private static RespuestaHttp enviarPostJson(RestConfig cfg, String jsonBody) {
        HttpURLConnection conn = null;
        try {
            URL url = new URL(cfg.endpoint);
            conn = (HttpURLConnection) url.openConnection();

            if (cfg.ignorarSsl && conn instanceof HttpsURLConnection) {
                HttpsURLConnection httpsConn = (HttpsURLConnection) conn;
                if (sslContextPermisivo != null) {
                    httpsConn.setSSLSocketFactory(sslContextPermisivo.getSocketFactory());
                }
                httpsConn.setHostnameVerifier(HOSTNAME_VERIFIER_PERMISIVO);
            }

            conn.setRequestMethod("POST");
            conn.setConnectTimeout(cfg.connectTimeout);
            conn.setReadTimeout(cfg.readTimeout);
            conn.setDoOutput(true);

            conn.setRequestProperty("Content-Type", "application/json; charset=UTF-8");
            conn.setRequestProperty("Accept", "application/json, text/plain, */*");

            if (!cfg.authHeader.isEmpty()) {
                conn.setRequestProperty("Authorization", cfg.authHeader);
            }
            if (!cfg.apiKeyName.isEmpty() && !cfg.apiKeyValue.isEmpty()) {
                conn.setRequestProperty(cfg.apiKeyName, cfg.apiKeyValue);
            }

            byte[] payloadBytes = jsonBody.getBytes(StandardCharsets.UTF_8);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(payloadBytes);
                os.flush();
            }

            int status = conn.getResponseCode();
            InputStream responseStream = (status >= 200 && status < 400)
                    ? conn.getInputStream()
                    : conn.getErrorStream();

            String body = leerStream(responseStream);
            return new RespuestaHttp(status, body);

        } catch (Exception e) {
            return new RespuestaHttp(-1, "EXCEPCION: " + e.getClass().getSimpleName() + " - " + e.getMessage());
        } finally {
            if (conn != null) {
                conn.disconnect();
            }
        }
    }

    private static void configurarSslPermisivo() {
        try {
            System.setProperty("https.protocols", "TLSv1.2,TLSv1.3");
            System.setProperty("jdk.tls.client.protocols", "TLSv1.2,TLSv1.3");
            System.setProperty("sun.security.ssl.allowUnsafeRenegotiation", "true");

            TrustManager[] trustAllCerts = new TrustManager[]{
                new X509TrustManager() {
                    @Override
                    public X509Certificate[] getAcceptedIssuers() {
                        return new X509Certificate[0];
                    }

                    @Override
                    public void checkClientTrusted(X509Certificate[] certs, String authType) {
                    }

                    @Override
                    public void checkServerTrusted(X509Certificate[] certs, String authType) {
                    }
                }
            };

            SSLContext sc = SSLContext.getInstance("TLS");
            sc.init(null, trustAllCerts, new SecureRandom());
            sslContextPermisivo = sc;

            HttpsURLConnection.setDefaultSSLSocketFactory(sc.getSocketFactory());
            HttpsURLConnection.setDefaultHostnameVerifier(HOSTNAME_VERIFIER_PERMISIVO);
        } catch (Exception e) {
            System.err.println("[AVISO] No se pudo configurar bypass SSL/TLS: " + e.getMessage());
        }
    }

    private static String leerStream(InputStream is) throws IOException {
        if (is == null) {
            return "";
        }
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        byte[] data = new byte[4096];
        int nRead;
        while ((nRead = is.read(data, 0, data.length)) != -1) {
            buffer.write(data, 0, nRead);
        }
        return new String(buffer.toByteArray(), StandardCharsets.UTF_8);
    }

    private static int localizarColumnaJson(List<String> headers) {
        for (int i = 0; i < headers.size(); i++) {
            String h = headers.get(i).trim().toUpperCase();
            if (h.equals("REQUEST_XFILE_MARCA_FISICO")
                    || h.equals("REQUEST_XFILE_MARCA_VIRTUAL")
                    || h.startsWith("REQUEST_XFILE")) {
                return i;
            }
        }
        return -1;
    }

    private static List<String> parsearLineaCsv(String linea) {
        List<String> resultado = new ArrayList<>();
        StringBuilder sb = new StringBuilder();
        boolean enComillas = false;

        for (int i = 0; i < linea.length(); i++) {
            char c = linea.charAt(i);
            if (enComillas) {
                if (c == '"') {
                    if (i + 1 < linea.length() && linea.charAt(i + 1) == '"') {
                        sb.append('"');
                        i++;
                    } else {
                        enComillas = false;
                    }
                } else {
                    sb.append(c);
                }
            } else {
                if (c == '"') {
                    enComillas = true;
                } else if (c == ',') {
                    resultado.add(sb.toString());
                    sb.setLength(0);
                } else {
                    sb.append(c);
                }
            }
        }
        resultado.add(sb.toString());
        return resultado;
    }

    private static String escaparCsv(String valor) {
        if (valor == null) {
            return "";
        }
        String limpio = valor.replace("\r", "").replace("\n", "");
        if (limpio.contains(",") || limpio.contains("\"")) {
            limpio = "\"" + limpio.replace("\"", "\"\"") + "\"";
        }
        return limpio;
    }

    private static String quitarExtension(String nombreArchivo) {
        int idx = nombreArchivo.lastIndexOf('.');
        return (idx > 0) ? nombreArchivo.substring(0, idx) : nombreArchivo;
    }
}