const fs = require('fs');
const path = require('path');
try {
    const serverCode = fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8');
    // Try to parse the syntax
    require('./server.js');
    console.log('SYNTAX_OK');
} catch (error) {
    console.log('SYNTAX_ERROR:' + error.message);
}
