$.ajax({
    url: 'https://localhost:8448/SymProcesa_Escaneo',
    type: 'GET',
    timeout: 15000,
    success: function (data) {
        // Procesar respuesta Base64
    },
    error: function (jqXHR, textStatus) {
        if (jqXHR.status === 0) {
            if (textStatus === 'timeout') {
                // El servicio respondió lento o el escáner no devolvió imagen a tiempo
                showDialog('Tiempo de espera agotado al comunicarse con el componente de escaneo local.');
            } else {
                // status === 0 sin timeout engloba: bloqueo CORS/PNA, servicio detenido o certificado no confiable
                showDialog(
                    'No fue posible conectar con el servicio local de escaneo (puerto 8448). ' +
                    'Verifique que el componente Symetry esté ejecutándose y que los permisos de red local/CORS estén habilitados.'
                );
            }
        } else {
            // Errores HTTP reales donde el navegador sí recibió respuesta del servidor (404, 405, 500, etc.)
            showDialog('El servicio de escaneo devolvió un error HTTP ' + jqXHR.status + '.');
        }
    }
});